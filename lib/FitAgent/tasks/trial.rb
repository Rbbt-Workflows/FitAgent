require_relative '../execution'
require_relative '../review'
require_relative '../trial'

module FitAgent
  def self.trial_messages(run)
    Execution.response(run)
  end

  def self.trial_report(rules, messages, source, failure: nil)
    evaluator = Trial.new(JSON.parse(Open.read(rules)))
    raise ParameterException, 'No response messages' if messages.empty? && !failure
    report = messages.empty? ? {checks: [], calls: []} : evaluator.evaluate(messages)
    report.merge!(stop: 'execution_failed', failure: failure, matched: nil) if failure
    report.merge(source: source)
  end

  dep :use_case, canfail: true
  input :rules, :file, 'Path to a JSON file with a nonempty array of call checks, outside the worker inputs', nil, required: true
  task :trial => :json do |rules|
    run = step(:use_case)
    failure = Execution.failure(run)
    messages = Execution.response(run, partial: !!failure)
    report = FitAgent.trial_report(rules, messages, run.path.to_s, failure: failure)
    Review.trial(self, report, rules, run: run)
  end

  dep :agent_ask
  input :rules, :file, 'Path to a JSON file with a nonempty array of call checks, outside the worker inputs', nil, required: true
  task :response_trial => :json do |rules|
    probe = step(:agent_ask)
    report = FitAgent.trial_report(rules, probe.load, probe.path.to_s)
    Review.trial(self, report, rules, transcript: probe.path)
  end

  input :transcript, :file, 'Path to a Scout chat file. All recorded calls count, including earlier turns', nil, required: true
  input :rules, :file, 'Path to a JSON file with a nonempty array of call checks, outside the worker inputs', nil, required: true
  task :transcript_trial => :json do |transcript, rules|
    report = FitAgent.trial_report(rules, Chat.parse(Open.read(transcript)), transcript.to_s)
    Review.trial(self, report, rules, transcript: transcript)
  end
end
