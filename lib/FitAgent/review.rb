require 'fileutils'
require 'json'

module FitAgent
  # Evaluation Steps retain their normal result. Export selected evidence
  # without copying the sandbox, environment or endpoint configuration.
  module Review
    module_function

    def write(step, result)
      root = step.file('review').to_s
      FileUtils.mkdir_p(root)
      yield root
      result
    end

    def copy(root, dest, *names)
      base = File.realpath(root.to_s)
      names.each do |name|
        source = File.join(base, name)
        unless File.realpath(source) == source && File.file?(source)
          raise ArgumentError, "Expected regular review file: #{name}"
        end
        target = File.join(dest, name)
        FileUtils.mkdir_p(File.dirname(target))
        FileUtils.cp(source, target)
      end
    end

    def execution(run, dest)
      if Execution.failure(run)
        Execution.evidence(run, dest)
        return unless run.info[:sandbox] && File.file?(File.join(run.info[:sandbox], 'main.chat'))
      end
      copy(run.info[:sandbox], dest, 'main.chat')
      boundary = run.info.slice(:prompt_bytes, :prompt_sha256)
      File.write(File.join(dest, 'boundary.json'), JSON.pretty_generate(boundary))
    end

    def trial(step, report, rules, run: nil, transcript: nil)
      write(step, report) do |root|
        FileUtils.cp(rules.to_s, File.join(root, 'rules.json'))
        if run
          execution(run, root)
        else
          FileUtils.cp(transcript.to_s, File.join(root, 'main.chat'))
        end
      end
    end
  end
end
