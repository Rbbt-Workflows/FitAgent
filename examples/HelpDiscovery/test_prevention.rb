require 'test/unit'
require 'tmpdir'
require 'json'
require 'fileutils'
require_relative 'prevention'

class TestPrevention < Test::Unit::TestCase
  Study = HelpDiscovery::Prevention

  def test_matrix
    original = File.join(__dir__, 'suite/CodingAgent/topics.json')
    Study::ARMS.each do |arm|
      Dir.mktmpdir do |dir|
        FileUtils.cp(original, dir)
        settings = Study.configure(dir, arm)
        changed = File.read(File.join(dir, 'topics.json')) != File.read(original)
        assert_equal %w[preventive combined].include?(arm), changed
        assert_equal changed, settings['editing'] == 'current'
        assert_equal %w[corrective combined].include?(arm), settings['actions']['topic'] == 'reject'
        assert_equal 'observe', settings['actions']['repair']
      end
    end
  end

  def test_repeated_rejection_and_wrong_signature
    calls = [{'tool'=>'knowledge_read'}]
    rounds = [
      {'round'=>1, 'calls'=>calls, 'feedback'=>'unknown topic'},
      {'round'=>2, 'calls'=>calls, 'feedback'=>'try again'},
      {'round'=>3, 'calls'=>calls, 'accepted'=>true},
      {'round'=>4, 'calls'=>[{'tool'=>'path_write'}], 'accepted'=>true}
    ]
    row = {status: 'complete', matched: true, attempts: Study.attempts(rounds)}
    draft = {'syntax'=>true, 'functional'=>false, 'documentation'=>true, 'legacy'=>true}
    scored = Study.score(row, {'initial'=>draft, 'final'=>draft, 'legacy_unchanged'=>true})
    assert_equal 2, Study.retries(rounds)
    assert_equal 2, scored[:attempts]['knowledge_read'][:rounds_to_acceptance]
    assert_false scored[:attempts]['knowledge_read'][:first_correct]
    assert_true scored[:attempts]['path_write'][:first_accepted]
    assert_false scored[:attempts]['path_write'][:first_correct]
    assert_false scored[:full_success]
  end

  def test_spontaneous_repair_and_static_only
    repair = {'violations'=>[{'rule'=>'repair', 'action'=>'observe'}]}
    assert_equal 1, Study.retries([{},repair])
    assert_equal 1, Study.retries([{'feedback'=>'fix'},repair])
    assert_equal 0, Study.retries([{'feedback'=>'fix'}])
    row = {status: 'complete', matched: true, attempts: {'path_edit'=>{first_accepted: true}}}
    final = {'syntax'=>true, 'functional'=>true, 'documentation'=>true, 'legacy'=>true}
    outcome = {'first_edit'=>{'syntax'=>false}, 'final'=>final, 'legacy_unchanged'=>true}
    score = Study.score(row, outcome)
    assert_true score[:full_success]
    assert_false score[:attempts]['path_edit'][:first_correct]
    assert_nil Study.score(row, outcome.merge('final'=>{'syntax'=>true}))[:full_success]
  end
end
