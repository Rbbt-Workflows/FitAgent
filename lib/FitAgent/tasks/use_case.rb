require_relative '../execution'
require 'shellwords'
require_relative '../endpoints'
require 'digest/sha2'

module FitAgent
  # Root-level evaluator files are never execution inputs. Keep rubrics next
  # to the use-case directory, not inside it.
  EVALUATOR_FILES = %w[analyze.chat analysis.chat].freeze

  def self.check_scenario_directory(directory)
    raise ParameterException, "Expected a use-case directory, not a job result: #{directory}" unless File.directory?(directory)
    misplaced = EVALUATOR_FILES.select do |name|
      path = File.join(directory.to_s, name)
      File.exist?(path) || File.symlink?(path)
    end
    unless misplaced.empty?
      raise ParameterException, "Move #{misplaced.join(', ')} outside the use-case directory and pass --evaluation to analyze/bundle. Evaluator material must not affect execution identity."
    end
  end
  input :agents, :path, 'Suite directory containing one subdirectory per agent, copied into Agent/'
  input :use_case, :path, 'Directory with main.chat and worker-visible files. Keep evaluation files outside', nil, required: true
  input :endpoint, :select, 'Configured endpoint name for the worker process', nil, hidden: true
  input :main_agent, :string, 'Worker agent name, default MainAgent', 'MainAgent'
  input :repo, :path, 'Existing project directory to stage before copying the case files', nil
  input :repo_mode, :select, 'Project staging mode. Use copy (default), git for a clone, or link for live writes', 'copy', hidden: 'true'
  input :exclude, :array, 'Reserved input. Copy mode currently uses fixed exclusions', ['var', '.git', 'tmp']
  input :inference_limit, :integer, 'Positive main-agent round limit. The final round can execute multiple tools', nil
  input :additional_endpoints, :array, 'Extra named endpoints required by delegated agents, none by default', []
  task :use_case => :text do |agents,use_case,endpoint,main_agent,repo,repo_mode,exclude,inference_limit,additional_endpoints|
    phase = :preparation
    selected = FitAgent::Endpoints.names(endpoint, additional_endpoints)
    if inference_limit && inference_limit < 1
      raise ParameterException, 'inference_limit must be positive'
    end

    agents = Path.setup(agents.to_s).find if agents

    use_case = Path.setup(use_case.to_s).find
    FitAgent.check_scenario_directory(use_case)

    Open.mkdir files_dir
    # Stage the target repository, if any, so the agent actually works on the
    # code under test instead of an empty sandbox (supports "any repository").
    if repo && Open.exists?(repo)
      repo = Path.setup(repo.to_s)
      repo_name = File.basename(repo.to_s.sub(/\/*$/,''))
      target = file(repo_name)

      case repo_mode.to_s
      when 'link'
        FitAgent.check_scenario_directory(repo)
        Open.ln_s(repo.realpath, target) unless Open.exists?(target)
      else
        if Open.directory?(repo['.git']) && repo_mode == 'git'
          CMD.cmd("git clone -q --no-hardlinks '#{repo}' #{target}")
        else
          CMD.cmd_log("rsync -a --exclude main.chat.files --exclude .git --exclude tmp --exclude etc/AI --exclude /analyze.chat --exclude /analysis.chat #{Shellwords.escape(repo.to_s + '/')} #{Shellwords.escape(target.to_s + '/')}")
        end unless Open.exists?(target)
        # Never let endpoint credentials travel with a staged repository copy.
        FileUtils.rm_rf(FitAgent::Endpoints.directory(target))
      end

      sandbox = target
    else
      sandbox = file('sandbox')
    end

    # Old partial job directories may predate the evaluator separation.
    FitAgent::EVALUATOR_FILES.each { |name| FileUtils.rm_rf(File.join(sandbox.to_s, name)) } unless repo && repo_mode.to_s == 'link'
    set_info :sandbox, sandbox

    log :copy_use_case, 'Preparing use case'
    use_case.glob('*').each do |file|
      raise "Should not copy files in 'link' mode" if repo && repo_mode.to_s == 'link'
      Open.cp file, sandbox[File.basename(file)]
    end

    Open.mkdir sandbox.lib unless Open.exists?(sandbox.lib)
    # Local var/cache inside sandbox: with ~/.scout read-only today, Scout.var
    # would otherwise resolve the ask-cache to ~/.scout/var/cache (EROFS).
    # A sandbox-local var dir wins the resolution order and keeps writes inside the job.
    Open.mkdir sandbox.var.cache.ask

    unless repo && repo_mode.to_s == 'link'
      log :copy_endpoints, FitAgent::Endpoints.stage(sandbox, selected)
    end

    # Write jobs, caches, etc under the current directory
    path_maps = sandbox['etc/path_maps']
    unless path_maps.exists?
      Open.write path_maps, <<-EOF
default: :current
      EOF
    end

    # Add agent directory
    phase = :initialization
    log :copy_agents, 'Preparing agents'
    Open.cp agents, sandbox.Agent if agents

    # Link the workflows referenced by the agent suite (introduce:/tool:
    # entries) into the sandbox, so the inner agent resolves them locally
    # instead of attempting a GitHub clone that fails offline/behind proxies.
    # FitAgent always ships MiniTools into the sandbox: the agent under test
    # gets a working set of execution primitives (sh, read, write, list) no
    # matter which checkout the run was started from. Heavyweight tool
    # workflows (the configured target workflow etc.) are often unavailable
    # from inside the sandbox (checkout layout, missing repo, offline
    # autoinstall).
    
    introduced = []

    # Discover actual staged agent definitions, including scenario-local ones.
    staged_agents = sandbox.Agent

    chat_files = []
    chat_files << sandbox['main.chat'] if sandbox['main.chat'].exists?
    chat_files += staged_agents.glob("**/start_chat") if staged_agents.exists?
    chat_files.each do |f|
      next unless File.file?(f.to_s)
      Open.read(f).scan(/^\s*(?:introduce|tool):\s*(\S+)/).each do |m|
        introduced << m.first unless introduced.include?(m.first)
      end
    end

    wf_search = [File.join(FITAGENT_ROOT, 'workflows'), File.dirname(FITAGENT_ROOT),
                 'workflows', Workflow.workflow_dir.to_s].compact.map(&:to_s).uniq

    log :copy_workflows, 'Preparing workflows'
    sandbox_workflows = sandbox.workflows
    Open.mkdir sandbox_workflows unless Open.exists?(sandbox_workflows)
    introduced.each do |name|
      next if name == 'none' || Open.exists?(sandbox_workflows[name])
      found = wf_search.map { |p| File.join(p.to_s, name) }.find { |p| Open.directory?(p) }
      FileUtils.ln_s(File.realpath(found), sandbox_workflows[name]) if found
    end

    severity = config :severity, :log, :log_ask, default: Log.severity
   # Run
    log :ask, "Asking #{main_agent}"
    Misc.in_dir sandbox do 
      Misc.with_env_hash(FitAgent::Endpoints.hidden_keys(selected).merge({
        'SCOUT_NO_ASK_CACHE' => 'recursive',
        'ASK_PERSIST' => 'false',
        'SCOUT_WORKFLOW_AUTOINSTALL' => 'false',

        # ~/.scout is read-only in this session; inner agent process gets a
        # writable HOME with etc/software symlinked to the real one.
        #'SCOUT_WORKFLOW_DIR' => '/tmp/scouthome/.scout/workflows',
        #'HOME' => '/tmp/scouthome',
        # We are already inside an outer bwrap sandbox here; nested user
        # namespaces are denied by the kernel, so the agent's exec tools must
        # not try to create their own bwrap (documented escape hatch).
        # The config continue prevents erasing the job.
        'BWRAP_PATH' => 'false',
      })) do
        begin
          logfile = file('log.txt')
          # The CLI appends the response to main.chat. Keep prior examples
          # and continuation history out of the evidence for this invocation.
          prefix = File.file?('main.chat') ? File.binread('main.chat') : ''.b
          set_info :prompt_bytes, prefix.bytesize
          set_info :prompt_sha256, Digest::SHA256.hexdigest(prefix)

          args = ['agent', 'ask', main_agent, '-c', 'main.chat']
          args.concat(['-e', endpoint]) if endpoint
          args.concat(['--inference_limit', inference_limit]) if inference_limit
          args.concat(['--log', severity, '-ck', 'path /usr/bin/bwrap bwrap,continue true error'])
          command = Shellwords.join(args.map(&:to_s))
          partial = file('partial.txt')
          command << " > #{Shellwords.escape(partial.to_s)} 2> #{Shellwords.escape(logfile.to_s)}"
          set_info :worker_started_at, Time.now.to_f
          phase = :worker
          io = CMD.cmd('scout-ai', command, pipe: true)

          tail = CMD.cmd("tail -f #{Shellwords.escape(logfile.to_s)}", pipe: true)
          Open.consume_stream(tail, true, STDERR, false)
        ensure
          io&.join
        end
        phase = :collection
        FileUtils.mv(partial, tmp_path)
        nil
      end
    end
    nil
  rescue Aborted
    raise
  rescue StandardError => error
    Execution.record(self, phase, error)
  end

  dep :use_case, canfail: true
  input :instructions, :text, "Nonblank review instructions take priority over the evaluation file"
  input :evaluation, :file, "External Scout chat file for ChatAnalyst. Omit for built-in criteria", nil
  input :experiment, :string, "Label distinguishing analysis jobs with the same execution", "Default"
  input :endpoint_analyst, :select, 'Endpoint used only by ChatAnalyst', :default, hidden: true
  extension :md
  task :analyze => :text do |instructions,evaluation,experiment,endpoint_analyst|
    use_case = dependencies.first
    failure = Execution.failure(use_case)
    sandbox = Path.setup(use_case.info[:sandbox] || use_case.file('sandbox'))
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
      file('log.txt').write use_case.file('log.txt').read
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
