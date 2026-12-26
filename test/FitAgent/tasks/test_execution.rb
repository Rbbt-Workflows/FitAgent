require 'test/unit'
require 'tmpdir'
require_relative '../../../workflow'

class TestExecution < Test::Unit::TestCase
  def test_preparation_failure_is_unassessed
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'analysis.chat'), 'private')
      job = FitAgent.job(:bundle, File.basename(dir), use_case: dir)
      job.produce
      run = job.step(:use_case)
      assert run.error?
      assert_kind_of ScoutException, run.exception
      assert_equal 'preparation', JSON.parse(File.read(job.file('failure.json')))['phase']
      assert_include File.read(job.file('analyze.md')), 'unassessed'
    end
  end

  def test_failed_worker_preserves_partial_evidence
    old = ENV['PATH']
    Dir.mktmpdir do |dir|
      ENV['PATH'] = dir + ':' + old
      File.write(File.join(dir, 'scout-ai'), <<~SH)
        #!/bin/sh
        echo called >> #{dir}/count
        echo partial
        echo diagnostic >&2
        echo 'assistant: incomplete' >> main.chat
        mkdir -p etc/AI
        echo secret > etc/AI/private
        echo draft > draft.rb
        exit 17
      SH
      File.chmod(0755, File.join(dir, 'scout-ai'))
      Dir.mkdir(File.join(dir, 'case'))
      args = {use_case: File.join(dir, 'case')}
      job = FitAgent.job(:bundle, File.basename(dir), args.merge(skip_analysis: true))
      job.produce
      assert_equal 'worker', JSON.parse(File.read(job.file('failure.json')))['phase']
      assert_include File.read(job.file('log.txt')), 'diagnostic'
      assert_include File.read(job.file('partial.txt')), 'partial'
      assert File.file?(job.file('files/draft.rb'))
      refute File.exist?(job.file('files/etc/AI/private'))
      rules = File.join(dir, 'rules.json')
      File.write(rules, '[{"require":{"tool":"read"}}]')
      trial = FitAgent.job(:trial, File.basename(dir), args.merge(rules: rules))
      trial.produce
      assert_nil trial.load['matched']
      assert_equal 'execution_failed', trial.load['stop']
      invalid = File.join(dir, 'invalid.json')
      File.write(invalid, '[]')
      broken = FitAgent.job(:trial, File.basename(dir), args.merge(rules: invalid))
      assert_raise(ArgumentError) { broken.exec }
      analyze = FitAgent.job(:analyze, File.basename(dir), args.dup)
      analyst = Object.new
      attachments = []
      analyst.define_singleton_method(:file) { |path| attachments << File.basename(path) }
      analyst.define_singleton_method(:user) { |_| nil }
      analyst.define_singleton_method(:start) { nil }
      analyst.define_singleton_method(:save_file=) { |_| nil }
      analyst.define_singleton_method(:chat) { 'Partial review' }
      original = LLM.method(:load_agent)
      begin
        LLM.define_singleton_method(:load_agent) { |*| analyst }
        assert_equal 'Partial review', analyze.exec
        assert_include attachments, 'failure.json'
        assert_include attachments, 'log.txt'
        analyst.define_singleton_method(:chat) { raise 'evaluator bug' }
        assert_raise(RuntimeError) { analyze.exec }
      ensure
        LLM.define_singleton_method(:load_agent, original)
      end
      assert_equal 1, File.readlines(File.join(dir,'count')).size
    end
  ensure
    ENV['PATH'] = old
  end
end
