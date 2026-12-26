require 'test/unit'
require 'tmpdir'
require_relative 'workflow'

class TestHelpCampaign < Test::Unit::TestCase
  # Exercise the Step graph and exported review with a deterministic worker.
  def test_aborted_route_is_an_observation
    Dir.mktmpdir do |dir|
      root = Path.setup(dir)
      root['workflow.rb'].write "# inert ScoutCoder fixture\n"
      Open.mkdir root.lib
      worker = root['scout-ai']
      worker.write <<~'SH'
        #!/bin/sh
        set -eu
        test -f workflows/ScoutCoder/workflow.rb
        test -f Agent/CodingAgent/execution_policy.rb
        arm=$(cat Agent/CodingAgent/arm)
        echo "{\"arm\":\"$arm\",\"status\":\"aborted\",\"rounds\":[]}" > route-result.json
        printf '\nassistant: stopped\n' >> main.chat
        echo stopped
      SH
      File.chmod(0755, worker)
      Misc.with_env_hash('PATH' => "#{dir}:#{ENV['PATH']}") do
        job = HelpDiscovery.job(:campaign, root.basename.to_s,
          study: 'prevention', provider: 'offline', scoutcoder: dir)
        job.produce
        rows = JSON.parse(job.path.read).fetch('trials')
        assert_equal HelpDiscovery::Prevention::ARMS, rows.map { |row| row.fetch('arm') }
        rows.each_with_index do |row, i|
          assert_equal ['aborted', false, false], row.values_at('status', 'matched', 'full_success')
          review = job.file(format('review/trial-%03d', i + 1))
          assert_equal row['arm'], review['Agent/CodingAgent/arm'].read
          assert_equal 'assistant', JSON.parse(review['trial.json'].read)['stop']
          assert JSON.parse(review['outcome.json'].read)['legacy_unchanged']
          assert_false review['etc/AI'].exists?
        end
      end
    end
  end
end
