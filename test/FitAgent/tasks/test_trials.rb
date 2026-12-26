require 'test/unit'
require 'tmpdir'
require_relative '../../../workflow'

class TestTrials < Test::Unit::TestCase
  def call(name, args = {})
    {role: :function_call, content: {id: name, name: name, arguments: args}.to_json}
  end

  def assess(messages, *rules)
    FitAgent::Trial.new(JSON.parse(rules.to_json)).evaluate(messages)
  end

  def test_route_and_diagnostic_evidence
    chat = [call('read', topic: 'example'), call('write', path: 'batch'),
            call('write', path: 'batch_id', intent: 'repair'), call('validate')]
    report = assess(chat,
      {require: {tool: 'read', arguments: {topic: %w[draft example]}}},
      {before: [{tool: 'read'}, {tool: 'write'}]},
      {forbid: {tool: 'read', arguments: {topic: 'promotion'}}},
      {first: {tool: 'write', arguments: {path: 'batch_id'}}},
      {every: {tool: 'write', present: ['intent']}},
      {require: {tool: 'validate', status: 'ok'}})
    refute report[:matched]
    assert_equal [true, true, true, false, false, false], report[:checks].map { |c| c[:passed] }
    assert_equal [1], report[:checks][4][:messages]
    assert_not_include report.to_json, 'repair'
  end

  def test_missing_reversed_and_invalid_evidence
    chat = [call('write'), call('read')]
    refute assess(chat, before: [{tool: 'read'}, {tool: 'write'}])[:matched]
    refute assess(chat, every: {tool: 'edit'})[:matched]
    refute assess(chat, forbid: {tool: 'read'})[:matched]
    assert_raise(ArgumentError) { assess(chat, allow: {tool: 'write'}) }
    assert_raise(ArgumentError) { assess(chat, forbid: {tool: 'read', argumnts: {}}) }
    assert_raise(ArgumentError) { assess([{role: :function_call, content: 'bad'}], forbid: {tool: 'read'}) }
  end

  def test_probe_and_transcript
    Dir.mktmpdir do |dir|
      rules = File.join(dir, 'rules.json')
      File.write(rules, [{require: {tool: 'read', status: 'error'}}].to_json)
      fixture = File.join(dir, 'response.chat')
      result = {id: 'read', content: {exception: 'unknown topic'}.to_json}
      File.write(fixture, Chat.print([call('read'), {role: :function_call_output, content: result.to_json}]))
      replay = FitAgent.job(:transcript_trial, File.basename(dir), transcript: fixture, rules: rules)
      replay.produce
      assert replay.load['matched']
      assert File.file?(replay.file('review/main.chat'))
      probe = FitAgent.job(:agent_ask, File.basename(dir), chat: 'user: test')
      FileUtils.mkdir_p(File.dirname(probe.path))
      FileUtils.cp(fixture, probe.path)
      trial = FitAgent.job(:response_trial, File.basename(dir), 'FitAgent#agent_ask' => probe, rules: rules)
      assert_equal probe.path.to_s, trial.dependencies.first.path.to_s
      assert trial.exec[:matched]
      assert File.file?(trial.file('review/main.chat'))
    end
  end

  # Use native jobs, replacing only the external model process.
  def test_fresh_calls_only_and_rubric_reuse
    Dir.mktmpdir do |dir|
      original = ENV['PATH']
      ENV['PATH'] = dir + ':' + original
      command = File.join(dir, 'scout-ai')
      File.write(command, <<~SH)
        #!/bin/sh
        echo "$@" > args.txt
        cat >>main.chat <<'END'

        meta: inference_limit_reached=true

        function_call: {"id":"1","name":"read","arguments":{"topic":"batch"}}

        function_call_output: {"id":"1","content":"done"}
        END
        echo done
      SH
      File.chmod(0755, command)
      scenario = File.join(dir, 'case')
      Dir.mkdir(scenario)
      File.write(File.join(scenario, 'main.chat'), Chat.print([call('old'), {role: :user, content: 'Ω'}]))
      a, b = %w[read old].map do |tool|
        file = File.join(dir, "#{tool}.json")
        File.write(file, [{require: {tool: tool, status: 'ok'}}].to_json)
        file
      end
      name = File.basename(dir)
      suite = File.join(dir, 'experimental')
      FileUtils.mkdir_p(File.join(suite, 'Priest'))
      File.write(File.join(suite, 'Priest', 'start_chat'), 'system: review doctrine')
      inputs = {use_case: scenario, agents: suite, endpoint: 'mock', inference_limit: 1}
      trial = FitAgent.job(:trial, name, inputs.merge(rules: a))
      run = trial.step(:use_case)
      alternative = FitAgent.job(:trial, name, inputs.merge(rules: b))
      assert_equal run.path.to_s, alternative.step(:use_case).path.to_s
      assert_not_equal trial.path.to_s, alternative.path.to_s
      assert_not_equal run.path.to_s, FitAgent.job(:use_case, name, inputs.merge(inference_limit: 2)).path.to_s
      trial.produce
      assert_equal 'inference_limit', trial.load['stop']
      assert trial.load['matched']
      sandbox = run.info[:sandbox].to_s
      assert_include File.read(File.join(sandbox, 'args.txt')), '--inference_limit 1'
      assert File.file?(File.join(sandbox, 'Agent', 'Priest', 'start_chat'))
      refute File.exist?(File.join(sandbox, 'read.json'))
      review = trial.file('review').to_s
      refute File.exist?(trial.file('review.tar.gz'))
      assert_equal %w[boundary.json main.chat rules.json], Dir.children(review).sort
      assert_equal File.binread(File.join(sandbox, 'main.chat')), File.binread(File.join(review, 'main.chat'))
      assert_equal File.read(a), File.read(File.join(review, 'rules.json'))
      alternative.produce
      refute alternative.load['matched']
      assert_equal ['read'], alternative.load['calls'].map { |c| c['tool'] }
      File.write(File.join(sandbox, 'main.chat'), 'changed')
      assert_raise(ParameterException) { FitAgent.trial_messages(run) }
    ensure
      ENV['PATH'] = original
    end
  end
end
