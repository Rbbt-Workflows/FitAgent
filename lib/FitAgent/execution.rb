require 'json'
require 'find'
require 'fileutils'

module FitAgent
  module Execution
    module_function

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
        path = File.join(step.info[:sandbox], 'agent-failure.json')
        if File.file?(path) && !File.symlink?(path) && File.mtime(path).to_f >= step.info[:worker_started_at]
          begin
            details[:worker] = JSON.parse(File.read(path, 65536).scrub)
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
      FileUtils.mkdir_p(directory)
      File.write(File.join(directory, 'failure.json'), JSON.pretty_generate(record))
      %w[log.txt partial.txt].each do |name|
        source = run.file(name).to_s
        FileUtils.cp(source, File.join(directory, name)) if File.file?(source) && !File.symlink?(source)
      end
    end

    def partial_work?(run)
      return true if File.size?(run.file('partial.txt'))
      each_output(run) do |_, name|
        if name == 'main.chat'
          return true if File.size(File.join(run.info[:sandbox], name)) > run.info[:prompt_bytes].to_i
        elsif !name.start_with?('var/', 'etc/') && name != 'agent-failure.json'
          return true
        end
      end
      false
    end

    def each_output(run)
      base = run.info[:sandbox]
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
        dest = File.join(target.to_s, relative)
        FileUtils.mkdir_p(File.dirname(dest))
        FileUtils.cp(path, dest)
      end
    end
  end
end
