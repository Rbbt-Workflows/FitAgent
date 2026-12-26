require 'did_you_mean'
require 'json'
require_relative 'execution_policy' unless defined?(FitAgent::ExecutionPolicy)

module CodingAgent
  class HelpRoute
    Divergence = FitAgent::ExecutionPolicy::Divergence

    def initialize(policy, tools)
      @policy, @tools = policy, tools
      @guard = FitAgent::ExecutionPolicy.new(policy.fetch('actions', {}))
      @target = policy.fetch('target')
      @steps = policy.fetch('steps')
      @index = 0
      @seen = []
      @phase = 'search'
      @rounds = []
    end

    def check(condition, reason)
      raise Divergence, reason unless condition
    end

    def missing
      (@policy.fetch('required') - @seen) +
        @policy.fetch('one_of').filter_map { |group| group.join('|') if (group & @seen).empty? }
    end

    # Parallel calls are proposed together, before any result is visible.
    def check_opening(names)
      check(names.include?('knowledge_search'), 'opening batch requires knowledge_search')
      allowed = %w[knowledge_search path_kinds task_inputs]
      check((names - allowed).empty?, 'only search and read-only metadata in opening batch')
    end

    def check_call(name, args, batch_size)
      check(@tools.key?(name), "unknown tool #{name}")
      check((args.keys & %w[save_as return_path jobname exec_type refresh allow_recursive]).empty?, 'use direct results')
      case name
      when 'knowledge_search'
        check(String === args['query'] && !args['query'].strip.empty?, 'empty question')
      when 'knowledge_read'
        id = args['topic']
        allowed = @policy['required'] + @policy['one_of'].flatten + @policy['optional']
        unless allowed.include?(id) && TOPICS.key?(id)
          ids = allowed & TOPICS.keys
          suggestion = DidYouMean::SpellChecker.new(dictionary: ids).correct(id.to_s).first
          hint = suggestion ? "Try the exact ID #{suggestion.inspect}." : 'Search again and copy the id field.'
          @guard.violation(@event, 'topic', "Unexpected topic #{id.inspect}. #{hint} Retry the entire batch.")
        end
      when 'task_inputs'
        unless %w[Labels .].include?(args['workflow']) && args['task'] == 'sample_id'
          @guard.violation(@event, 'metadata', 'only Labels.sample_id',
                           advice: 'Use task_inputs with workflow Labels and task sample_id, or omit this optional inspection.')
        end
      when 'path_kinds'
        check([nil, 'task'].include?(args['kind']), 'only task kinds')
      else
        check(args['kind'] == 'task' && args['path'] == @target &&
              [nil, 'tmp'].include?(args['location']), 'wrong draft address')
        return if name == 'path_read'
        check(batch_size == 1, 'isolate each mutation and validation')
        expected = @steps.fetch(@index).fetch('tool')
        repair = name == 'path_edit' && expected == 'path_validate'
        unless repair
          check(name == expected, "expected #{expected} before #{name}")
        end
        check(missing.empty?, "missing help: #{missing.join(', ')}")
        if name == 'path_write'
          source = args['content'].to_s
          check(source.lines.first.to_s.strip == 'module Labels' &&
                source.match?(/^\s*task\s+:#{Regexp.escape(@target)}\b/) && !source.match?(/^\s*desc\b/), 'write code before desc')
        elsif name == 'path_edit'
          check_documentation(args, repair)
        end
      end
    end

    def check_documentation(args, repair)
      if repair
        @guard.violation(@event, 'repair', 'expected path_validate before path_edit', observable: true)
      end
      selector = {'type'=>'lines', 'start'=>1, 'end'=>repair ? 2 : 1}
      text = args['replacement'].to_s
      return if args['selector'] == selector && text.match?(/\A[ \t]+desc[ \t]+[^\r\n]+(?:\r?\n)?\z/)
      advice = TOPICS.fetch('documentation').fetch('body') if defined?(TOPICS)
      example = "  desc 'Double a number.'\n".to_json
      hint = "Use #{selector.to_json} and exactly one indented desc line. The final newline is optional."
      @guard.violation(@event, 'documentation', hint,
                       advice: "#{advice} For this operation use #{selector.to_json}. Example replacement: #{example}")
    end

    def advance(name, args, result)
      check(!result['error'], "tool error: #{name}")
      body = result.fetch('content')
      if name.start_with?('path_')
        body = JSON.parse(body) if String === body && body.lstrip.start_with?('{')
        check(!body.key?('exception'), body['exception']) if Hash === body
        if %w[path_write path_edit path_validate].include?(name)
          check(Hash === body, "unexpected result for #{name}")
        end
      end
      case name
      when 'knowledge_search'
        @phase = @steps.first.fetch('phase') if @phase == 'search'
      when 'knowledge_read'
        check(body == TOPICS.fetch(args['topic']).fetch('body'), 'topic delivery failed')
        @seen |= [args['topic']]
      when 'path_write'
        check(body['written'] == true, 'write failed')
        File.write('implementation.rb', args.fetch('content'))
      when 'path_edit'
        check(body['changed'] == true, 'edit failed')
        if @policy['editing'] && @steps.fetch(@index).fetch('tool') == 'path_edit'
          File.write('first-edit.rb', body.fetch('content'))
        end
      when 'path_validate'
        unless body['ok'] == true
          @guard.violation(@event, 'validation', 'invalid draft',
                           advice: 'Inspect the validation diagnostics. To replace the desc line use lines start 1 end 2, then validate again.')
        end
      end
      if name == @steps.fetch(@index).fetch('tool')
        @index += 1
        @phase = @index == @steps.size ? 'complete' : @steps.fetch(@index).fetch('phase')
      end
    end

    ADVICE = 'Once you have the batch specification, documentation convention and either the draft recipe or a worked example, stop reading help. Proceed directly to the implementation.'.freeze

    def advise(history, arm)
      return if @policy.key?('actions') || @advised || arm == 'baseline'
      return unless arm == 'guided' || (arm == 'assisted' && missing.empty?)
      @advised = @rounds.size + 1
      if arm == 'guided'
        initial = history.find { |m| m[:role].to_s == 'system' }
        initial[:content] = initial[:content] + "\n" + ADVICE
      else
        history << {role: :system, content: ADVICE}
      end
    end

    def proposal_input(name, args)
      input = args.slice('topic', 'query', 'kind', 'path', 'location', 'workflow', 'task', 'selector')
      return input unless name == 'path_edit'
      text = args['replacement']
      input.merge(keys: args.keys.sort, replacement_type: text.class.name,
                  indented: text.to_s.match?(/\A[ \t]+/),
                  desc: text.to_s.match?(/\A[ \t]*desc[ \t]+/),
                  lines: text.to_s.lines.size, newline: text.to_s.end_with?("\n"),
                  literal_backslash_n: text.to_s.end_with?('\\n'))
    end

    # Capture a whole proposed batch using inert callbacks. Only dispatch
    # after checking every call. Preserve annotations on the history copy.
    def proposal(history, event)
      @event = event
      captured = []
      capture = proc { |name, args| captured << [name.to_s, args.dup]; 'pending' }
      pending = @tools.transform_values { |_, definition| [capture, definition] }
      response = yield(pending, history.dup)
      # Preserve even denied calls without placing them in executed chat history.
      proposed = response.reject { |message| message[:role].to_s == 'function_call_output' }
      entry = {round: event[:round], response: proposed}
      File.open('proposals.jsonl', 'a') { |io| io.puts JSON.generate(entry) } if @recording
      originals = response.filter_map do |message|
        next unless message[:role].to_s == 'function_call'
        call = JSON.parse(message[:content])
        args = call['arguments']
        args = JSON.parse(args) if String === args
        check(Hash === args, 'expected object arguments')
        event[:calls] << {tool: call['name'], intent: args['intent'],
                          input: proposal_input(call['name'], args)}
        call.merge('arguments' => args)
      end
      check(originals.any?, 'stopped before validation')
      check(originals.map { |c| c['name'] } == captured.map(&:first), 'unknown tool or invalid arguments')
      check_opening(captured.map(&:first)) if @phase == 'search'
      calls = originals.zip(captured).map do |call, (_, args)|
        clean = JSON.parse(JSON.generate(args))
        check_call(call['name'], clean, originals.size)
        call.merge('arguments' => clean)
      end
      [calls, originals]
    end

    def run(history, arm, &inference)
      offset = history.size
      @recording = true
      File.write('proposals.jsonl', '')
      @policy.fetch('max_rounds').times do |index|
        advise(history, arm)
        event = {round: index + 1, phase: @phase, calls: []}
        @rounds << event
        File.write('progress.chat', Chat.print(history))
        calls, originals = proposal(history, event, &inference)
        messages = LLM.process_calls(@tools, calls, history_calls: originals)
        event[:dispatched] = true
        history.concat(messages)
        outputs = messages.select { |m| m[:role].to_s == 'function_call_output' }
        check(outputs.size == calls.size, 'missing result')
        calls.zip(outputs).each do |call, output|
          advance(call['name'], call['arguments'], JSON.parse(output[:content]))
        end
        event[:accepted] = true
        event[:missing] = missing
        @ready ||= index + 1 if missing.empty?
        break if @phase == 'complete'
      rescue FitAgent::ExecutionPolicy::Rejected => error
        event[:feedback] = "#{event[:dispatched] ? 'Validation failed' : 'Batch rejected without execution'}: #{error.message}"
        history << {role: :user, content: event[:feedback]}
        event[:missing] = missing
      end
      check(@phase == 'complete', 'inference budget exhausted')
      finish(history, offset, arm, 'complete')
    rescue Divergence, JSON::ParserError => e
      finish(history, offset, arm, 'aborted', e.message)
    end

    def finish(history, offset, arm, status, reason = nil)
      record = {arm: arm, status: status, reason: reason, ready: @ready,
                advice_round: @advised, topics: @seen, rounds: @rounds}
      File.write('route-result.json', JSON.pretty_generate(record))
      File.unlink('progress.chat') if File.file?('progress.chat')
      history.drop(offset) + [{role: :assistant, content: record.except(:rounds).to_json}]
    end
  end
end
