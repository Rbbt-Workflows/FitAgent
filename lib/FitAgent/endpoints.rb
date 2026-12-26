require 'fileutils'
require 'json'

module FitAgent
  # Only worker endpoints belong in the staged project. The analyst runs
  # in a different Step and resolves its own configuration.
  module Endpoints
    module_function

    def names(endpoint, extras)
      primary = endpoint.to_s
      if primary.empty?
        primary = Scout::Config.get(:endpoint, :ask, :llm,
          env: 'ASK_ENDPOINT,LLM_ENDPOINT,ENDPOINT,LLM,ASK', default: 'default').to_s
      end
      ([primary] + Array(extras)).map(&:to_s).uniq.each do |name|
        raise ParameterException, 'Expected a plain endpoint name' unless name.match?(/\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z/)
      end
    end

    def key_name(name)
      "SCOUT_AI_#{name.upcase}_KEY"
    end

    def hidden_keys(selected)
      allowed = selected.map { |name| key_name(name) }
      ENV.keys.grep(/\ASCOUT_AI_.*_KEY\z/).reject { |key| allowed.include?(key) }.to_h { |key| [key, nil] }
    end

    def directory(root)
      etc = File.join(root.to_s, 'etc')
      raise ParameterException, 'Refusing a symlinked sandbox etc directory' if File.symlink?(etc)
      File.join(etc, 'AI')
    end

    def stage(root, selected, source: Scout.etc.AI)
      dest = directory(root)
      raise ParameterException, 'Refusing a symlinked sandbox etc/AI' if File.symlink?(dest)
      # A retry or a copied project may contain an outdated credential set.
      FileUtils.rm_rf(dest)
      FileUtils.mkdir_p(dest, mode: 0700)
      copied = injected = 0
      selected.each do |name|
        path = source[name].find_with_extension(:yaml).to_s
        next unless File.file?(path) # An offline backend may need no file.
        body = File.read(path)
        key = ENV[key_name(name)]
        if key && !key.empty? && body.sub!(/^key[ \t]*:[ \t]*[^\n]*/) { "key: #{JSON.generate(key)}" }
          injected += 1
        end
        target = File.join(dest, File.basename(path))
        next if File.exist?(target)
        File.open(target, File::WRONLY | File::CREAT | File::EXCL, 0600) { |out| out.write(body) }
        copied += 1
      end
      "Staged #{copied} of #{selected.size} endpoint definitions (#{injected} key overrides)"
    end
  end
end
