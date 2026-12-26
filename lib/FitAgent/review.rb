require 'json'

module FitAgent
  # Evaluation Steps retain their normal result. Export selected evidence
  # without copying the sandbox, environment or endpoint configuration.
  module Review
    module_function

    def write(step, result)
      root = step.file('review')
      Open.mkdir root
      yield root
      result
    end

    # A worker may have replaced an evidence file or its parent with a link.
    def regular_file(root, name)
      source = Path.setup(File.realpath(root))[name]
      unless File.file?(source) && File.realpath(source) == source
        raise ArgumentError, "Expected regular review file: #{name}"
      end
      source
    end

    def copy(root, dest, *names)
      names.each { |name| Open.cp regular_file(root, name), dest[name] }
    end

    def execution(run, dest)
      sandbox = Execution.sandbox(run)
      if Execution.failure(run)
        Execution.evidence(run, dest)
        return unless sandbox && File.file?(sandbox['main.chat'])
      end
      copy(sandbox, dest, 'main.chat')
      boundary = run.info.slice(:prompt_bytes, :prompt_sha256)
      dest['boundary.json'].write JSON.pretty_generate(boundary)
    end

    def trial(step, report, rules, run: nil, transcript: nil)
      write(step, report) do |root|
        Open.cp rules, root['rules.json']
        if run
          execution(run, root)
        else
          Open.cp transcript, root['main.chat']
        end
      end
    end
  end
end
