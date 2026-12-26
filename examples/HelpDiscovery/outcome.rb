require 'json'
require 'tmpdir'
require 'timeout'
require 'ripper'
require 'rbconfig'

module HelpDiscovery
  module Outcome
    module_function

    # Process isolation protects the evaluator's Ruby state. It is not a
    # security boundary. Only enable execution inside a disposable runner.
    def check(source, execute)
      return nil unless source
      return {'syntax'=>false} unless Ripper.sexp(source)
      return {'syntax'=>true} unless execute

      Dir.mktmpdir('labels-') do |dir|
        File.write(File.join(dir, 'draft.rb'), source)
        env = ENV.to_h.slice('PATH', 'GEM_HOME', 'GEM_PATH', 'RUBYLIB', 'LD_LIBRARY_PATH', 'LIBRARY_PATH', 'LANG')
        env['HOME'] = dir
        pid = Process.spawn(env, RbConfig.ruby, File.join(__dir__, 'check_draft.rb'),
                            chdir: dir, unsetenv_others: true, pgroup: true,
                            in: File::NULL, out: File::NULL, err: File.join(dir, 'stderr'))
        begin
          status = Timeout.timeout(30) { Process.wait2(pid).last }
        rescue Timeout::Error
          Process.kill('KILL', -pid)
          Process.wait(pid)
          return {'syntax'=>true, 'timeout'=>true}
        end
        unless status.success?
          raise "Draft checker failed (#{status}): #{File.read(File.join(dir, 'stderr'), 2000)}"
        end
        JSON.parse(File.read(File.join(dir, 'checks.json'))).merge('syntax'=>true)
      end
    end

    def evaluate(run, execute)
      root = run.info[:sandbox]
      return {} unless root && File.directory?(root)
      read = lambda do |name|
        path = File.join(File.realpath(root), name)
        next unless File.file?(path)
        raise "Unexpected evidence link: #{name}" unless File.realpath(path) == path
        File.read(path)
      end
      initial = read.call('implementation.rb')
      final = read.call('share/tasks/batch_id.rb')
      first_edit = read.call('first-edit.rb')
      draft = check(final, execute)
      {initial: initial == final ? draft : check(initial, execute), final: draft,
       first_edit: first_edit == final ? draft : check(first_edit, execute),
       legacy_unchanged: read.call('workflow.rb') == File.read(File.join(__dir__, 'case/workflow.rb'))}
    end
  end
end
