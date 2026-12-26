require 'test/unit'
require 'tmpdir'
require_relative '../../../workflow'

class TestFitAgentEndpoints < Test::Unit::TestCase
  Stage = FitAgent::Endpoints

  def test_selection_and_private_files
    Dir.mktmpdir do |dir|
      source = Path.setup(File.join(dir, 'source'))
      root = File.join(dir, 'root')
      dest = File.join(root, 'etc/AI')
      FileUtils.mkdir_p([source.to_s, dest])
      File.write(File.join(dest, 'stale'), 'old')
      %w[worker-1 helper.yaml unrelated].each { |name| File.write(File.join(source.to_s, name), "key: old\n") }
      selected = Stage.names('worker-1', %w[helper helper])
      assert_equal %w[worker-1 helper], selected
      Misc.with_env_hash('SCOUT_AI_WORKER-1_KEY'=>'new: #quoted', 'SCOUT_AI_UNRELATED_KEY'=>'private') do
        summary = Stage.stage(root, selected, source: source)
        assert_equal %w[helper.yaml worker-1], Dir.children(dest).sort
        assert_equal 'new: #quoted', YAML.safe_load_file(File.join(dest, 'worker-1'))['key']
        assert_equal 'old', YAML.safe_load_file(File.join(dest, 'helper.yaml'))['key']
        assert_equal 0600, File.stat(File.join(dest, 'worker-1')).mode & 0777
        assert_not_include summary, 'quoted'
        Misc.with_env_hash(Stage.hidden_keys(selected)) do
          assert_nil ENV['SCOUT_AI_UNRELATED_KEY']
          assert_equal 'new: #quoted', ENV['SCOUT_AI_WORKER-1_KEY']
        end
        assert_equal 'private', ENV['SCOUT_AI_UNRELATED_KEY']
      end
    end
  end

  def test_invalid_names_and_redirects
    assert_raise(ParameterException) { Stage.names('worker', ['../private']) }
    Dir.mktmpdir do |dir|
      File.symlink(dir, File.join(dir,'etc'))
      assert_raise(ParameterException) { Stage.stage(dir, ['worker']) }
    end
  end
end
