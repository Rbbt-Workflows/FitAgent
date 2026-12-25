require 'test/unit'
require 'tmpdir'
require 'fileutils'
require_relative '../../../workflow'

class TestEvaluationLayout < Test::Unit::TestCase
  def test_separate_rubric_and_legacy_rejection
    Dir.mktmpdir do |dir|
      scenario=File.join(dir,'case'); FileUtils.mkdir_p(scenario)
      File.write(File.join(scenario,'main.chat'),'user: Work')
      File.write(File.join(dir,'case.analyze.chat'),'user: Evaluate')
      FitAgent.check_scenario_directory(scenario)
      %w[analyze.chat analysis.chat].each do |name|
        path=File.join(scenario,name); File.write(path,'private')
        assert_raise(ParameterException) { FitAgent.check_scenario_directory(scenario) }
        File.unlink(path)
      end
      File.symlink(File.join(dir,'absent'),File.join(scenario,'analyze.chat'))
      assert_raise(ParameterException) { FitAgent.check_scenario_directory(scenario) }
      assert_raise(ParameterException) { FitAgent.check_scenario_directory(File.join(scenario,'main.chat')) }
    end
  end

  def test_bundle_dependency_selection
    Dir.mktmpdir do |dir|
      evaluation = File.join(dir, 'rubric.chat')
      File.write(evaluation, 'user: Assess the result')
      run = FitAgent.job(:use_case, 'existing', use_case: dir)
      options = {'FitAgent#use_case' => run, evaluation: evaluation}
      bundle = FitAgent.job(:bundle, 'with-analysis', options.dup)
      analysis = bundle.step(:analyze)
      assert_equal run.path.to_s, analysis.step(:use_case).path.to_s
      assert_equal evaluation, analysis.recursive_inputs[:evaluation].to_s
      skipped = FitAgent.job(:bundle, 'without-analysis', options.merge(skip_analysis: true))
      assert_nil skipped.step(:analyze)
    end
  end
end
