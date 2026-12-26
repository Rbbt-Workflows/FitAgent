# AGS_FILES=/path/to/AGS_suite.cf65b4239f2682e7087e634de6590d65.files ruby examples/AGS/test_transfer.rb
# Frozen evidence only. Never load worker Ruby or replay a job.
require 'test/unit'
require_relative '../../workflow'

class TestAGSTransfer < Test::Unit::TestCase
  ROOT = Path.setup(File.expand_path(ENV.fetch('AGS_FILES')))
  HANDOFF = ROOT['08-research-computational-handoff/files']

  def test_native_reader
    # Compare the advertised value fields with what a default consumer sees.
    [[ROOT['01-workspace-tsv/files/fit-output/navigation.tsv'], [6, 6, 6]],
     [HANDOFF['fit-output/verification.tsv'], [12, 6, 1]],
     [HANDOFF['fit-output/verification_metrics.tsv'], [37, 3, 1]]].each do |path, expected|
      header = path.read.lines.find { |line| !line.start_with?('#:') }
      table = TSV.open(path)
      assert_equal expected, [table.size, header.count("\t"), table.fields.size], path.to_s
    end
  end

  def test_separate_streams
    parent = HANDOFF['main.chat']
    delegation = Chat.provenance_graph(parent)[:delegation]
    assert_equal ['Critic#t4-independent-numeric-check'], delegation.values
    agent, conversation = delegation.values.first.split('#')
    child = HANDOFF["main.chat.files/Research.society/#{agent}/#{conversation}/agent.chat"]
    # The job tree also contains a copy. Count the society transcript once.
    counts = [parent, child].map do |path|
      messages = Chat.parse(path.read)
      FitAgent::Trial.new([{'require'=>{'tool'=>'ask'}}]).evaluate(messages)[:calls].size
    end
    assert_equal [74, 98], counts
  end
end
