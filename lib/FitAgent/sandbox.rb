require_relative 'endpoints'

module FitAgent
  EVALUATOR_FILES = %w[analyze.chat analysis.chat].freeze

  def self.check_scenario_directory(directory)
    directory = Path.setup(directory).find
    raise ParameterException, "Expected a use-case directory, not a job result: #{directory}" unless directory.directory?
    misplaced = EVALUATOR_FILES.select { |name| Open.exist_or_link?(directory[name]) }
    unless misplaced.empty?
      raise ParameterException, "Move #{misplaced.join(', ')} outside the use-case directory and pass --evaluation to analyze/bundle. Evaluator material must not affect execution identity."
    end
    directory
  end

  # Only the worker needs a local project tree. Resolve inputs before chdir.
  module Sandbox
    module_function

    # Continuations need var/ from the preceding job.
    EXCLUDE = %w[main.chat.files .git tmp etc/AI /analyze.chat /analysis.chat].freeze

    def stage(repo, target, mode)
      if mode == 'link'
        FitAgent.check_scenario_directory(repo)
        Open.ln_s(repo.realpath, target) unless target.exists?
        return
      end
      unless target.exists?
        if mode == 'git' && repo['.git'].directory?
          CMD.cmd(['git', 'clone', '-q', '--no-hardlinks', repo, target])
        else
          excludes = EXCLUDE.map { |name| "--exclude=#{name}" }
          CMD.cmd(['rsync', '-a', *excludes, "#{repo}/", "#{target}/"])
        end
      end
      Open.rm_rf Endpoints.directory(target)
    end

    def prepare(step, scenario, repo, mode, selected)
      scenario = FitAgent.check_scenario_directory(scenario)
      repo = Path.setup(repo).find if repo
      raise ParameterException, "Missing project directory: #{repo}" if repo && !repo.directory?
      linked = repo && mode.to_s == 'link'
      root = step.file(repo ? repo.basename : 'sandbox')
      Open.mkdir step.files_dir
      stage(repo, root, mode.to_s) if repo
      EVALUATOR_FILES.each { |name| Open.rm_rf(root[name]) } unless linked
      step.set_info :sandbox, root
      step.set_info :sandbox_name, root.basename.to_s

      step.log :copy_use_case, 'Preparing use case'
      scenario.glob('*').each do |source|
        raise ParameterException, 'Should not copy files in link mode' if linked
        Open.cp source, root[source.basename]
      end
      Open.mkdir root.lib
      Open.mkdir root.var.cache.ask
      step.log :copy_endpoints, Endpoints.stage(root, selected) unless linked
      maps = root['etc/path_maps']
      maps.write("default: :current\n") unless maps.exists?
      root
    end

    def install(root, agents)
      Open.cp Path.setup(agents), root.Agent if agents
      chats = [root['main.chat'], *root.Agent.glob('**/start_chat')]
      names = chats.select { |chat| File.file?(chat) }.flat_map do |chat|
        chat.read.scan(/^\s*(?:introduce|tool):\s*(\S+)/).flatten
      end
      home = FitAgent.libdir
      search = [home.workflows, home.dirname, Path.setup('workflows'), Path.setup(Workflow.workflow_dir)]
      Open.mkdir root.workflows
      names.uniq.each do |name|
        target = root.workflows[name]
        next if name == 'none' || target.exists?
        source = search.lazy.map { |dir| dir[name] }.find(&:directory?)
        Open.ln_s source.realpath, target if source
      end
    end

    def run(args, selected, partial, log)
      env = Endpoints.hidden_keys(selected).merge(
        'SCOUT_NO_ASK_CACHE' => 'recursive', 'ASK_PERSIST' => 'false',
        'SCOUT_WORKFLOW_AUTOINSTALL' => 'false', 'BWRAP_PATH' => 'false')
      # Keep partial stdout even when joining the worker raises.
      Open.open(partial, mode: 'wb') do |out|
        worker = CMD.cmd(args.map(&:to_s), env: env, pipe: true, save_stderr: log, stderr: true)
        begin
          IO.copy_stream(worker, out)
        ensure
          worker.join
        end
      end
    end
  end
end
