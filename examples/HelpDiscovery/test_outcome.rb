require 'test/unit'
require_relative 'outcome'

class TestHelpOutcome < Test::Unit::TestCase
  SOURCE = <<~'CODE'
    module Labels
      desc 'For example BX-0007. Negative numbers return INVALID.'
      input :number, :integer, 'N', nil, required: true
      task :batch_id => :string do |number|
        number < 0 ? 'INVALID' : 'BX-%04d' % number
      end
      export :batch_id
    end
  CODE

  def test_static_only
    assert_nil HelpDiscovery::Outcome.check(nil, false)
    assert_equal({'syntax'=>true}, HelpDiscovery::Outcome.check("raise 'never run'", false))
    broken = SOURCE.sub("INVALID.'", 'INVALID.')
    assert_equal({'syntax'=>false}, HelpDiscovery::Outcome.check(broken, true))
  end

  def test_concrete_example_need_not_copy_the_spec
    assert_true HelpDiscovery::Outcome.check(SOURCE.sub('BX-0007', 'BX-0042'), true)['documentation']
    assert_false HelpDiscovery::Outcome.check(SOURCE.sub('BX-0007', 'BX-042'), true)['documentation']
    assert_false HelpDiscovery::Outcome.check(SOURCE.sub('Negative', 'Nonnegative'), true)['documentation']
  end

  def test_known_local_fixture
    pass = HelpDiscovery::Outcome.check(SOURCE, true)
    assert pass.values_at('functional','documentation','legacy').all?
    assert_equal 6, pass.fetch('cases').size
    wrong = HelpDiscovery::Outcome.check(SOURCE.sub('input :number', 'input :batch_id'), true)
    assert_false wrong['functional']
    assert_false wrong['signature']
    assert wrong.fetch('cases').all? { |c| c['error'] }
  end
end
