require 'test/unit'
require 'tmpdir'
require 'scout-ai'
require_relative '../../lib/FitAgent/execution_policy'
require_relative 'suite/CodingAgent/route'

class TestHelpRoute < Test::Unit::TestCase
  def route
    policy = JSON.parse(File.read(File.join(__dir__, 'case/route.json')))
    tools = %w[path_kinds task_inputs knowledge_read knowledge_search path_write path_edit path_validate].to_h { |name| [name, nil] }
    CodingAgent::HelpRoute.new(policy, tools)
  end

  def opening(*batch)
    route.proposal([], {calls: []}) do |pending, _|
      batch.map do |name, args|
        pending.fetch(name).first.call(name, args)
        {role: :function_call, content: {name: name, arguments: args}.to_json}
      end
    end.first
  end

  def test_parallel_search_keeps_per_call_constraints
    search = ['knowledge_search', {'query'=>'draft'}]
    kinds = ['path_kinds', {'kind'=>'task'}]
    legacy = ['task_inputs', {'workflow'=>'Labels', 'task'=>'sample_id'}]
    assert_equal 2, opening(search, kinds).size
    assert_equal 3, opening(kinds, search, search).size
    assert_equal 2, opening(legacy, search).size
    error = CodingAgent::HelpRoute::Divergence
    assert_raise(error) { opening(kinds) }
    assert_raise(error) { opening(search, ['path_write', {}]) }
    assert_raise(error) { opening(search, ['knowledge_read', {'topic'=>'draft'}]) }
    assert_raise(error) { opening(search, ['task_inputs', {'task'=>'other'}]) }
    assert_raise(error) { opening(search, ['path_kinds', {'kind'=>'other'}]) }
    assert_raise(error) { opening(kinds, ['knowledge_search', {'query'=>''}]) }
  end

  def test_advice_requires_delivery_and_is_given_once
    baseline = [{role: :system, content: 'Work'}]
    route.advise(baseline, 'baseline')
    assert_equal 'Work', baseline.first[:content]
    route.advise(baseline, 'guided')
    assert_include baseline.first[:content], CodingAgent::HelpRoute::ADVICE
    test = route
    history = []
    test.advise(history, 'assisted')
    assert_empty history
    test.instance_variable_set(:@seen, %w[batch example documentation])
    2.times { test.advise(history, 'assisted') }
    assert_equal 1, history.size
    assert_equal CodingAgent::HelpRoute::ADVICE, history.first[:content]
  end

  def test_tools_study_has_no_advice
    %w[baseline structured narrow combined].each do |arm|
      worker = route
      history = []
      worker.advise(history, arm)
      worker.instance_variable_set(:@seen, %w[batch draft documentation])
      worker.advise(history, arm)
      assert_empty history
    end
  end

  def test_documentation_insertion_agrees_with_path_engine
    worker = route
    selector = {'type'=>'lines', 'start'=>1, 'end'=>1}
    source = "module Labels\n  export :batch_id\nend\n"
    line = "  desc 'For example BX-0042. Negative numbers return INVALID.'"
    agent = LLM.agent
    [line, line + "\n"].each do |text|
      worker.check_documentation({'selector'=>selector, 'replacement'=>text}, false)
      edited = agent.send(:path_apply_selector, source, selector, text)
      assert_equal source.lines.insert(1, line + "\n").join, edited
    end
    worker.instance_variable_set(:@event, {})
    ["module Labels\n" + line, line + "\n  export :other", line + "\n\n"].each do |text|
      assert_raise(CodingAgent::HelpRoute::Divergence) do
        worker.check_documentation({'selector'=>selector, 'replacement'=>text}, false)
      end
    end
  end

  def test_edit_summary_distinguishes_literal_and_real_newlines
    ["\n", "\\n", ""].each do |ending|
      args = {'replacement' => "  desc 'private text'" + ending}
      input = route.proposal_input('path_edit', args)
      assert_equal (ending == "\n"), input[:newline]
      assert_equal (ending == "\\n"), input[:literal_backslash_n]
      assert input[:desc] && input[:indented]
      assert_false input.to_json.include?('private text')
    end
  end

  def test_rejection_discards_the_whole_batch_and_charges_the_round
    policy = JSON.parse(File.read(File.join(__dir__, 'case/route.json')))
    policy.merge!('actions'=>{'metadata'=>'assist'}, 'max_rounds'=>2)
    tools = %w[knowledge_search task_inputs].to_h { |name| [name, [proc { flunk 'executed denied batch' }, nil]] }
    worker = CodingAgent::HelpRoute.new(policy, tools)
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        worker.run([], 'assisted') do |pending, history|
          assert_include history.last[:content], 'workflow Labels' unless history.empty?
          [['knowledge_search', {'query'=>'*'}], ['task_inputs', {}]].map do |name, args|
            pending.fetch(name).first.call(name, args)
            {role: :function_call, content: {name: name, arguments: args}.to_json}
          end
        end
        receipt = JSON.parse(File.read('route-result.json'))
        assert_equal 'inference budget exhausted', receipt['reason']
        assert_equal 2, receipt['rounds'].size
        assert receipt['rounds'].none? { |round| round['dispatched'] }
        assert_equal 2, File.readlines('proposals.jsonl').size
      end
    end
  end

  def test_policy_requires_opt_in_for_observation
    guard = FitAgent::ExecutionPolicy.new('repair'=>'observe','format'=>'reject')
    assert_raise(ArgumentError) { guard.violation({}, 'repair', 'wrong address') }
    assert_raise(FitAgent::ExecutionPolicy::Rejected) { guard.violation({}, 'format', 'bad format') }
    assert_raise(FitAgent::ExecutionPolicy::Divergence) { guard.violation({}, 'other', 'missing rule') }
    event = {}
    guard.violation(event, 'repair', 'extra edit', observable: true)
    assert_equal 'observe', event[:violations].first[:action]
  end

  def test_wrong_address_is_rejected_before_real_dispatch
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        worker = route
        worker.instance_variable_set(:@phase, 'discover')
        result = worker.run([], 'baseline') do |pending, _|
          args = {'kind'=>'task', 'path'=>'batch'}
          pending.fetch('path_write').first.call('path_write', args)
          [{role: :function_call, content: {name: 'path_write', arguments: args}.to_json}]
        end
        assert_equal [:assistant], result.map { |m| m[:role] }
        receipt = JSON.parse(File.read('route-result.json'))
        assert_equal 'aborted', receipt['status']
        assert_equal 'wrong draft address', receipt['reason']
        assert_nil receipt['rounds'].first['dispatched']
        proposal = JSON.parse(File.read('proposals.jsonl'))
        assert_equal 1, proposal['round']
        assert_equal 'batch', JSON.parse(proposal['response'].first['content']).dig('arguments', 'path')
      end
    end
  end
end
