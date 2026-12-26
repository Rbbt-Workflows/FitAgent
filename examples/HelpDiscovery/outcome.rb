require 'scout-essentials'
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
        dir = Path.setup(dir)
        dir['draft.rb'].write source
        env = ENV.to_h.slice('PATH', 'GEM_HOME', 'GEM_PATH', 'RUBYLIB', 'LD_LIBRARY_PATH', 'LIBRARY_PATH', 'LANG')
        env['HOME'] = dir
        pid = Process.spawn(env, RbConfig.ruby, Path.setup(__dir__)['check_draft.rb'],
                            chdir: dir, unsetenv_others: true, pgroup: true,
                            in: File::NULL, out: File::NULL, err: dir['stderr'])
        begin
          status = Timeout.timeout(30) { Process.wait2(pid).last }
        rescue Timeout::Error
          Process.kill('KILL', -pid)
          Process.wait(pid)
          return {'syntax'=>true, 'timeout'=>true}
        end
        unless status.success?
          raise "Draft checker failed (#{status}): #{Open.open(dir['stderr']) { |io| io.read(2000) }}"
        end
        JSON.parse(dir['checks.json'].read).merge('syntax'=>true)
      end
    end

    def evaluate(run, execute)
      root = FitAgent::Execution.sandbox(run)
      return {} unless root&.directory?
      read = lambda do |name|
        FitAgent::Review.regular_file(root, name).read if File.file?(root[name])
      end
      initial = read.call('implementation.rb')
      final = read.call('share/tasks/batch_id.rb')
      first_edit = read.call('first-edit.rb')
      draft = check(final, execute)
      {initial: initial == final ? draft : check(initial, execute), final: draft,
       first_edit: first_edit == final ? draft : check(first_edit, execute),
       legacy_unchanged: read.call('workflow.rb') == Path.setup(__dir__)['case/workflow.rb'].read}
    end
  end
end
