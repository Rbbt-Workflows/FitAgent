require_relative '../execution'
require_relative '../sandbox'

module FitAgent
  input :agents, :path, 'Suite directory containing one subdirectory per agent, copied into Agent/'
  input :use_case, :path, 'Directory with main.chat and worker-visible files. Keep evaluation files outside', nil, required: true
  input :endpoint, :select, 'Configured endpoint name for the worker process', nil, hidden: true
  input :main_agent, :string, 'Worker agent name, default MainAgent', 'MainAgent'
  input :repo, :path, 'Existing project directory to stage before copying the case files', nil
  input :repo_mode, :select, 'Project staging mode. Use copy (default), git for a clone, or link for live writes', 'copy', hidden: 'true'
  input :exclude, :array, 'Reserved input. Copy mode currently uses fixed exclusions', ['var', '.git', 'tmp']
  input :inference_limit, :integer, 'Positive main-agent round limit. The final round can execute multiple tools', nil
  input :additional_endpoints, :array, 'Extra named endpoints required by delegated agents, none by default', []
  task :use_case => :text do |agents, use_case, endpoint, main_agent, repo, repo_mode, _exclude, inference_limit, additional_endpoints|
    phase = :preparation
    selected = FitAgent::Endpoints.names(endpoint, additional_endpoints)
    if inference_limit && inference_limit < 1
      raise ParameterException, 'inference_limit must be positive'
    end

    sandbox = Sandbox.prepare(self, use_case, repo, repo_mode, selected)
    phase = :initialization
    Sandbox.install(sandbox, agents)
    severity = config :severity, :log, :log_ask, default: Log.severity
    args = ['scout-ai', 'agent', 'ask', main_agent, '-c', 'main.chat']
    args.concat(['-e', endpoint]) if endpoint
    args.concat(['--inference_limit', inference_limit]) if inference_limit
    args.concat(['--log', severity, '-ck', 'path /usr/bin/bwrap bwrap,continue true error'])

    log :ask, "Asking #{main_agent}"
    Execution.mark_prompt(self, sandbox['main.chat'])
    partial = file('partial.txt')
    Misc.in_dir sandbox do
      set_info :worker_started_at, Time.now.to_f
      phase = :worker
      Sandbox.run(args, selected, partial, file('log.txt'))
    end
    phase = :collection
    Open.mv partial, tmp_path
    nil
  rescue Aborted
    raise
  rescue StandardError => error
    Execution.record(self, phase, error)
  end
end
