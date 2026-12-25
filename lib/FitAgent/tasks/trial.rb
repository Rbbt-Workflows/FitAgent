require_relative '../trial'

module FitAgent
  def self.trial_messages(run)
    size = run.info[:prompt_bytes]
    raise ParameterException, 'Execution lacks a prompt boundary. Use transcript_trial on the response only.' unless size
    text = File.binread(File.join(run.info[:sandbox].to_s, 'main.chat'))
    prefix = text.byteslice(0, size)
    unless Digest::SHA256.hexdigest(prefix) == run.info[:prompt_sha256]
      raise ParameterException, 'The original chat prefix changed'
    end
    Chat.parse(text.byteslice(size..).force_encoding('UTF-8'))
  end

  def self.trial_report(rules, messages, source)
    raise ParameterException, 'No response messages' if messages.empty?
    Trial.new(JSON.parse(File.read(rules.to_s))).evaluate(messages).merge(source: source)
  end

  dep :use_case
  input :rules, :file, 'Path to a JSON file with a nonempty array of call checks, outside the worker inputs', nil, required: true
  task :trial => :json do |rules|
    run = dependencies.first
    FitAgent.trial_report(rules, FitAgent.trial_messages(run), run.path.to_s)
  end

  dep :agent_ask
  input :rules, :file, 'Path to a JSON file with a nonempty array of call checks, outside the worker inputs', nil, required: true
  task :response_trial => :json do |rules|
    probe = dependencies.first
    FitAgent.trial_report(rules, probe.load, probe.path.to_s)
  end

  input :transcript, :file, 'Path to a Scout chat file. All recorded calls count, including earlier turns', nil, required: true
  input :rules, :file, 'Path to a JSON file with a nonempty array of call checks, outside the worker inputs', nil, required: true
  task :transcript_trial => :json do |transcript, rules|
    FitAgent.trial_report(rules, Chat.parse(File.read(transcript.to_s)), transcript.to_s)
  end
end
