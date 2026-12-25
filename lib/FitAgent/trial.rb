require 'json'

module FitAgent
  # A retrospective check of the recorded calls in ONE response stream.
  # Each rule is independent. A match never implies that a tool succeeded.
  class Trial
    RULES = %w[require forbid first before every].freeze
    MATCH = %w[tool arguments present status].freeze

    def initialize(rules)
      raise ArgumentError, 'Expected a nonempty array of rules' unless Array === rules && rules.any?
      rules.each do |rule|
        unless Hash === rule && rule.size == 1 && RULES.include?(rule.keys.first)
          raise ArgumentError, "Unknown or ambiguous rule: #{rule.inspect}"
        end
        kind, pattern = rule.first
        if kind == 'before'
          raise ArgumentError, 'before requires two patterns' unless Array === pattern && pattern.size == 2
          pattern.each { |item| validate(item) }
        else
          validate(pattern)
        end
      end
      @rules = rules
    end

    def evaluate(messages)
      calls = Chat.tool_calls(messages)
      count = messages.count { |m| %w[function_call mcp_call].include?(m[:role].to_s) }
      raise ArgumentError, 'Unparseable tool call' unless count == calls.size
      events = calls.map { |call| event(call) }
      checks = @rules.map do |rule|
        passed, indices = check(events, *rule.first)
        {rule: rule, passed: passed, messages: indices}
      end
      {stop: stopping_point(messages), matched: checks.all? { |c| c[:passed] },
       checks: checks, calls: events.map { |e| e.reject { |key, _| key == :arguments } }}
    end

    private

    def stopping_point(messages)
      return 'inference_limit' if Chat.inference_limit_reached?(messages)
      last = messages.reverse_each.find { |m| !%w[meta previous_response_id].include?(m[:role].to_s) }
      last && last[:role].to_s == 'assistant' ? 'assistant' : 'other'
    end

    def validate(pattern)
      valid = Hash === pattern && (pattern.keys - MATCH).empty? &&
              String === pattern['tool'] && !pattern['tool'].strip.empty? &&
              Hash === pattern.fetch('arguments', {}) &&
              Array === pattern.fetch('present', []) &&
              pattern.fetch('present', []).all? { |key| String === key && !key.empty? } &&
              %w[ok error missing].include?(pattern.fetch('status', 'ok'))
      raise ArgumentError, "Invalid call pattern: #{pattern.inspect}" unless valid
    end

    def event(call)
      if call[:output_index] && call[:output_index] <= call[:call_index]
        raise ArgumentError, 'Output precedes its tool call'
      end
      args = call[:arguments]
      args = JSON.parse(args) if String === args
      raise ArgumentError, 'Missing tool name' if call[:name].to_s.empty?
      raise ArgumentError, 'Expected an argument object' unless args.nil? || Hash === args
      status = Chat.tool_call_status(call)
      {tool: call[:name], arguments: args || {}, message: call[:call_index],
       output: call[:output_index], status: {true => 'ok', false => 'error', nil => 'missing'}.fetch(status[:success])}
    end

    def matches?(event, pattern)
      return false unless event[:tool] == pattern['tool']
      return false if pattern.key?('status') && event[:status] != pattern['status']
      args = event[:arguments]
      pattern.fetch('arguments', {}).all? do |key, value|
        args.key?(key) && (Array === value ? value.include?(args[key]) : value == args[key])
      end && pattern.fetch('present', []).all? { |key| !args[key].to_s.strip.empty? }
    end

    def check(events, kind, pattern)
      if kind == 'before'
        left, right = pattern.map { |p| events.find { |e| matches?(e, p) } }
        return [!!(left && right && left[:message] < right[:message]),
                [left, right].compact.map { |e| e[:message] }]
      end

      targets = events.select { |e| e[:tool] == pattern['tool'] }
      hits = targets.select { |e| matches?(e, pattern) }
      case kind
      when 'require' then [hits.any?, hits.map { |e| e[:message] }]
      when 'forbid'  then [hits.empty?, hits.map { |e| e[:message] }]
      when 'first'   then [targets.any? && hits.first == targets.first, targets.first(1).map { |e| e[:message] }]
      when 'every'   then [targets.any? && hits.size == targets.size, (targets - hits).map { |e| e[:message] }]
      end
    end
  end
end
