require 'test/unit'
require 'tmpdir'
require_relative '../../../workflow'

class TestSandbox < Test::Unit::TestCase
  def test_literal_tool_inputs
    require_relative '../../../workflows/MiniTools/workflow'
    Dir.mktmpdir do |dir|
      source = Path.setup(dir)['source']
      target = Path.setup(dir)['existing']
      source.write 'contents'
      target.write 'old'
      MiniTools.job(:write_file, 'literal', path: target.to_s, content: source.to_s).exec
      assert_equal source, MiniTools.job(:read_file, 'literal', path: target.to_s).exec
      assert_equal 'contents', source.read
    end
  end

  def test_copy_and_continuation
    Dir.mktmpdir do |dir|
      root = Path.setup(dir)
      repo = root["source's project"]
      %w[var/jobs/receipt main.chat.files/stale tmp/scratch etc/AI/key analyze.chat].each do |name|
        repo[name].write 'prior'
      end
      target = root['new project']
      FitAgent::Sandbox.stage(repo, target, 'copy')
      assert_equal ['var/jobs/receipt'], target.glob('**/*').select { |p| File.file?(p) }.map { |p| p.relative_to(target) }
      assert_equal 'prior', repo['etc/AI/key'].read
    end
  end

  def test_git_and_link
    Dir.mktmpdir do |dir|
      root = Path.setup(dir)
      repo = root["source's project"]
      repo['main.chat'].write 'committed'
      git = ['git', '-C', repo]
      CMD.cmd(git + ['init', '-q'])
      CMD.cmd(git + ['add', 'main.chat'])
      CMD.cmd(git + ['-c', 'user.name=Test', '-c', 'user.email=test@example.org',
                     '-c', 'commit.gpgsign=false', 'commit', '-qm', 'fixture'])
      repo['main.chat'].write 'live'
      FitAgent::Sandbox.stage(repo, root.checkout, 'git')
      FitAgent::Sandbox.stage(repo, root.linked, 'link')
      assert_equal 'committed', root.checkout['main.chat'].read
      assert_equal repo.realpath, root.linked.realpath
      assert_equal 'live', root.linked['main.chat'].read
    end
  end

  def test_requested_workflows_only
    Dir.mktmpdir do |dir|
      root = Path.setup(dir)
      root['main.chat'].write "introduce: none\n"
      FitAgent::Sandbox.install(root, nil)
      assert_empty root.workflows.glob
      root['Agent/Worker/start_chat'].write "tool: MiniTools sh\n"
      FitAgent::Sandbox.install(root, nil)
      assert_equal FitAgent.libdir.workflows.MiniTools.realpath, root.workflows.MiniTools.realpath
    end
  end

  def test_moved_files_and_legacy_info
    Dir.mktmpdir do |dir|
      root = Path.setup(dir)
      run = Struct.new(:info, :files_dir) do
        def file(name)
          files_dir[name]
        end
      end.new({sandbox: '/old/node/project', sandbox_name: 'project'}, root)
      assert_equal root.project, FitAgent::Execution.sandbox(run)
      run.info.delete(:sandbox_name)
      assert_equal '/old/node/project', FitAgent::Execution.sandbox(run)
    end
  end

  def test_child_environment_and_failed_worker
    Dir.mktmpdir do |dir|
      root = Path.setup(dir)
      env = {'SCOUT_AI_OTHER_KEY'=>'hidden', 'SCOUT_AI_WORKER_KEY'=>'visible', 'ASK_PERSIST'=>'original'}
      Misc.with_env_hash(env) do
        command = ['sh', '-c', 'echo "$SCOUT_AI_WORKER_KEY/$SCOUT_AI_OTHER_KEY/$ASK_PERSIST"; echo message >&2; exit 7']
        assert_raise(ConcurrentStreamProcessFailed) do
          FitAgent::Sandbox.run(command, ['worker'], root.partial, root.logfile)
        end
        assert_equal "visible//false\n", root.partial.read
        assert_equal "message\n", root.logfile.read
        assert_equal env, ENV.to_h.slice(*env.keys)
      end
    end
  end
end
