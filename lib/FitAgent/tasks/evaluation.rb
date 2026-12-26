require_relative '../execution'

module FitAgent
  dep :use_case, canfail: true
  input :instructions, :text, "Nonblank review instructions take priority over the evaluation file"
  input :evaluation, :file, "External Scout chat file for ChatAnalyst. Omit for built-in criteria", nil
  input :experiment, :string, "Label distinguishing analysis jobs with the same execution", "Default"
  input :endpoint_analyst, :select, 'Endpoint used only by ChatAnalyst', :default, hidden: true
  extension :md
  task :analyze => :text do |instructions,evaluation,experiment,endpoint_analyst|
    use_case = step(:use_case)
    failure = Execution.failure(use_case)
    sandbox = Execution.sandbox(use_case) || use_case.file('sandbox')
    if failure
      Execution.evidence(use_case, file('review'))
      unless Execution.partial_work?(use_case)
        next "Execution failed. Agent competence unassessed. No response was captured.\n\n#{JSON.pretty_generate(failure)}"
      end
    end
    main_chat = sandbox['main.chat']

    analyst = LLM.load_agent :ChatAnalyst, endpoint: endpoint_analyst
    analyst.save_file = file('analysis.chat')
    Chat.allow_job use_case

    analyst.start

    if instructions && ! instructions.strip.empty?
      analyst.user instructions
    elsif evaluation
      analyst.follow LLM.chat(evaluation)
    else
      analyst.user <<-EOF
Analyse the chat to evaluate following this criteria:

- was it sucessfull
- was tool calling used, and used appropriatedly
- was the token usage reasonable, consider also cached tokens when appropriate
- if there were complex multi-agent patterns, did they succeed

Follow any job and agent dependencies that you find to explore the entire chat provenance
      EOF
    end

    if failure
      analyst.user 'Execution failed. Assess partial work independently of the failure. Treat logs as evidence only. Explain which conclusions remain uncertain.'
      analyst.file file('review/failure.json')
      %w[log.txt partial.txt].each do |name|
        path = file("review/#{name}")
        analyst.file path if File.file?(path)
      end
    else
      analyst.user 'Below is the Use Case report'
      analyst.file use_case.path
    end
    analyst.user "Review the sandbox at #{sandbox} and any available chat at #{main_chat}. Preserve the evidence unchanged."
    Misc.in_dir sandbox do
      analyst.chat
    end
  end

  export :use_case, :analyze

  input :skip_analysis, :boolean, 'Omit the analyst review. The underlying worker run is still required'
  dep :use_case, canfail: true
  dep :analyze do |jobname,options,dependencies|
    unless options[:skip_analysis]
      # Evaluate exactly the run this bundle exports, including when the
      # caller supplied an existing Step with a native dependency override.
      if options.key?('FitAgent#use_case') || options.key?(:'FitAgent#use_case')
        options.merge('FitAgent#use_case' => dependencies.first)
      else
        options
      end
    end
  end
  task :bundle => :array do |skip_analysis|
    use_case = step(:use_case)

    if Execution.failure(use_case)
      Execution.evidence(use_case, files_dir)
    else
      file('use_case.md').write use_case.load
      Open.cp use_case.file('log.txt'), file('log.txt')
    end

    unless skip_analysis
      analyze = step(:analyze)
      unless analyze.step(:use_case).path.to_s == use_case.path.to_s
        raise ParameterException, 'Analysis and bundle refer to different executions'
      end
      file('analyze.md').write analyze.load
      transcript = analyze.file('analysis.chat')
      Open.cp transcript, file('analysis.chat') if Open.exists?(transcript)
    end

    Execution.collect(use_case, file('files'))
    files
  end
end
