require 'json'
require 'find'
require 'digest/sha2'

module FitAgent
  module Execution
    module_function

    def sandbox(run)
      # A transferred Step can have a different files_dir on this host.
      name = run.info[:sandbox_name]
      name ? run.file(name) : Path.setup(run.info[:sandbox])
    end

    # Offsets and digests refer to the bytes the CLI appends to.
    def bytes(path)
      Open.read(path, mode: 'rb', nofix: true, noz: true)
    end

    def mark_prompt(step, chat)
      prefix = File.file?(chat) ? bytes(chat) : ''.b
      step.set_info :prompt_bytes, prefix.bytesize
      step.set_info :prompt_sha256, Digest::SHA256.hexdigest(prefix)
    end

    def response(run, partial: false)
      size = run.info[:prompt_bytes]
      chat = sandbox(run)&.join('main.chat')
      return [] if partial && !(size && chat && File.file?(chat))
      raise ParameterException, 'Execution lacks a prompt boundary. Use transcript_trial on the response only.' unless size
      text = bytes(chat)
      unless Digest::SHA256.hexdigest(text.byteslice(0, size)) == run.info[:prompt_sha256]
        raise ParameterException, 'The original chat prefix changed'
      end
      Chat.parse(text.byteslice(size..).force_encoding('UTF-8'))
    end

    # Only failures acknowledged by use_case are experimental observations.
    def failure(run)
      return unless run.error?
      record = run.info[:failure]
      raise run.exception unless record && ScoutException === run.exception
      record
    end

    def record(step, phase, error)
      details = {phase: phase, class: error.class.name, message: error.message,
                 backtrace: error.backtrace, job: step.path.to_s}
      # A subprocess can supply more precise attribution than its exit code.
      if phase == :worker
        path = sandbox(step)['agent-failure.json']
        if File.file?(path) && !File.symlink?(path) && File.mtime(path).to_f >= step.info[:worker_started_at]
          begin
            details[:worker] = JSON.parse(Open.open(path) { |io| io.read(65536).to_s.scrub })
          rescue JSON::ParserError
            details[:worker_notice] = 'Invalid or truncated agent-failure.json'
          end
        end
      end
      step.set_info(:failure, details)
      raise ScoutException, "Use case failed during #{phase}: #{error.message}"
    end

    def evidence(run, directory)
      record = failure(run)
      return unless record
      directory['failure.json'].write JSON.pretty_generate(record)
      %w[log.txt partial.txt].each do |name|
        source = run.file(name)
        Open.cp(source, directory[name]) if File.file?(source) && !File.symlink?(source)
      end
    end

    def partial_work?(run)
      return true if File.size?(run.file('partial.txt'))
      each_output(run) do |path, name|
        if name == 'main.chat'
          return true if Open.size(path) > run.info[:prompt_bytes].to_i
        elsif !name.start_with?('var/', 'etc/') && name != 'agent-failure.json'
          return true
        end
      end
      false
    end

    def each_output(run)
      base = sandbox(run)
      return unless base && File.directory?(base)
      root = File.realpath(base)
      started = run.info[:worker_started_at]
      return if !started && failure(run)
      cutoff = started || File.mtime(run.files_dir).to_f
      Find.find(root) do |path|
        next if path == root
        relative = path.delete_prefix(root + '/')
        Find.prune if relative.match?(%r{(?:\A|/)etc/AI(?:/|\z)}) || File.symlink?(path)
        next unless File.file?(path)
        yield path, relative if relative == 'main.chat' || File.mtime(path).to_f >= cutoff
      end
    end

    def collect(run, target)
      each_output(run) do |path, relative|
        Open.cp path, target[relative]
      end
    end
  end
end
