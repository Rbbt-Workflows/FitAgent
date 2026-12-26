require_relative 'prevention'
require_relative 'outcome'
require_relative '../../workflow'

module HelpDiscovery
  extend Workflow
  ROOT = Path.setup(__dir__)
  RECOVERY = JSON.parse(ROOT['recovery.json'].read).freeze
  STUDIES = {'advice' => %w[baseline guided assisted],
             'tools' => %w[baseline structured narrow combined],
             'recovery' => RECOVERY.keys,
             'prevention' => Prevention::ARMS}.freeze

  def self.arms(study)
    STUDIES.fetch(study.to_s) { raise ParameterException, 'Expected advice, tools, recovery or prevention' }
  end

  input :study, :string, 'Experiment design, advice (default), tools, recovery or prevention', 'advice'

  input :scoutcoder, :path, 'Path to the ScoutCoder checkout', nil, required: true
  task :prepare => :array do |study, scoutcoder|
    arms = HelpDiscovery.arms(study)
    arms.each do |arm|
      root = file(arm)
      Open.cp ROOT.case, root
      Open.cp ROOT.suite, root.Agent
      agent = root.Agent.CodingAgent
      agent.arm.write arm
      Open.cp FitAgent.libdir['lib/FitAgent/execution_policy.rb'], agent['execution_policy.rb']
      if %w[recovery prevention].include?(study)
        policy = root['route.json']
        settings = study == 'recovery' ? {'actions'=>RECOVERY.fetch(arm)} : Prevention.configure(agent, arm)
        config = JSON.parse(Open.read(policy)).merge(settings).merge('max_rounds'=>15)
        Open.write(policy, JSON.pretty_generate(config))
        prompt = agent['start_chat']
        Open.write(prompt, Open.read(prompt).sub('ten inference', 'fifteen inference'))
      end
      tools = root.workflows.ScoutCoder
      %w[workflow.rb lib].each { |part| Open.cp Path.setup(scoutcoder)[part], tools[part] }
    end
    arms
  end

  dep FitAgent, :trial
  input :execute_drafts, :boolean, 'Run generated Ruby. Use only in a disposable isolated runner', false
  task :outcome => :json do |execute_drafts|
    trial = dependencies.first
    run = trial.step(:use_case)
    result = Outcome.evaluate(run, execute_drafts)
    FitAgent::Review.write(self, result) { |root| HelpDiscovery.export_trial(trial, root) }
  end

  input :provider, :string, 'Worker endpoint name', nil, required: true
  input :repeats, :integer, 'Independent executions per arm', 1
  dep :prepare, compute: :produce
  dep :outcome, compute: :produce, use_case: nil, rules: nil, main_agent: 'CodingAgent' do |id, opts, deps|
    repeats = opts.fetch(:repeats, 1)
    raise ParameterException, 'Expected 1..30 repeats' unless (1..30).cover?(repeats)
    (1..repeats).flat_map do |rep|
      HelpDiscovery.arms(opts.fetch(:study, 'advice')).rotate(rep - 1).map do |arm|
        {jobname: "#{id}-#{arm}-#{rep}", inputs: {
          execute_drafts: opts.fetch(:execute_drafts, false),
          endpoint: opts.fetch(:provider), main_agent: 'CodingAgent',
          use_case: deps.first.file(arm), rules: ROOT['rules.json']}}
      end
    end
  end
  task :campaign => :json do |provider, repeats|
    rows = dependencies.drop(1).map do |job|
      row = HelpDiscovery.assess(job.dependencies.first)
      outcome = JSON.parse(Open.read(job.path))
      Prevention.score(row, outcome)
    end
    study = dependencies.first.inputs[:study]
    expected = HelpDiscovery.arms(study).to_h { |arm| [arm, repeats] }
    raise 'Unexpected trial arms' unless rows.map { |r| r[:arm] }.tally == expected
    result = {provider: provider, study: study, trials: rows}
    FitAgent::Review.write(self, result) do |root|
      FitAgent::Review.copy(ROOT, root, 'rules.json', 'case/workflow.rb')
      dependencies.drop(1).each_with_index do |job, index|
        dest = root[format('trial-%03d', index + 1)]
        Open.cp(job.file('review'), dest)
        Open.cp(job.path, dest['outcome.json'])
      end
    end
  end

  # Resolve the original Steps directly so pre-bundle trials work too.
  def self.export_trial(trial, dest)
    run = trial.step(:use_case)
    FitAgent::Review.execution(run, dest)
    Open.cp(trial.path, dest['trial.json'])
    Open.cp(trial.inputs[:rules], dest['rules.json'])
    sandbox = FitAgent::Execution.sandbox(run)
    return unless sandbox&.directory?
    names = %w[workflow.rb route.json route-result.json Agent/CodingAgent/start_chat
               Agent/CodingAgent/topics.json Agent/CodingAgent/workflow.rb Agent/CodingAgent/route.rb
               Agent/CodingAgent/arm]
    names.select! { |name| File.file?(sandbox[name]) } if FitAgent::Execution.failure(run)
    %w[implementation.rb first-edit.rb agent-failure.json progress.chat Agent/CodingAgent/execution_policy.rb share/tasks/batch_id.rb proposals.jsonl initial.chat tools.json].each do |name|
      names << name if File.exist?(sandbox[name])
    end
    FitAgent::Review.copy(sandbox, dest, *names)
  end

  def self.assess(trial)
    run = trial.step(:use_case)
    root = FitAgent::Execution.sandbox(run)
    report = JSON.parse(Open.read(trial.path))
    if report['failure']
      return {arm: File.basename(run.inputs[:use_case].to_s), job: run.path.to_s,
              status: 'execution_failed', failure: report['failure'], matched: nil}
    end
    route = JSON.parse(Open.read(root['route-result.json']))
    rounds = route.fetch('rounds')
    violations = rounds.flat_map { |round| round.fetch('violations', []) }
    ready = route['ready']
    after = ready && rounds.drop(ready).take_while { |r| r['calls'].none? { |c| c['tool'] == 'path_write' } }
    extra = after && after.sum { |r| r['calls'].count { |c| c['tool'].start_with?('knowledge_') } }
    draft = root['share/tasks/batch_id.rb']
    legacy = FitAgent::Execution.bytes(root['workflow.rb']) == FitAgent::Execution.bytes(ROOT['case/workflow.rb'])
    proposals = rounds.flat_map { |r| r['calls'] }
    first_write = rounds.find { |r| r['calls'].any? { |c| c['tool'] == 'path_write' } }
    description = File.file?(draft) && Open.read(draft).lines.find { |line| line.match?(/^\s*desc\s/) }
    documented = description && description.match?(/BX-\d{4,}/) && description.include?('INVALID')
    calls = Chat.tool_calls(FitAgent.trial_messages(run))
    {arm: route['arm'], job: run.path.to_s, status: route['status'], reason: route['reason'],
     attempts: Prevention.attempts(rounds),
     recovery_rounds: Prevention.retries(rounds),
     violations: violations, feedback_rounds: rounds.count { |round| round['feedback'] },
     recovered: violations.any? && route['status'] == 'complete',
     rounds: rounds.size, ready: ready, advice: route['advice_round'], extra_help: extra,
     topics: route['topics'], matched: report['matched'], checks: report['checks'].map { |c| c['passed'] },
     first_write: first_write && first_write['round'], proposed: proposals.size,
     rejected: rounds.last && !rounds.last['dispatched'] ? rounds.last['calls'] : [],
     intent: proposals.count { |c| !c['intent'].to_s.strip.empty? },
     calls: calls.size, documented: !!documented, draft: File.file?(draft), legacy: legacy}
  end
end
