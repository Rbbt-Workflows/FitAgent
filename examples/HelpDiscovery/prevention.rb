require 'scout-essentials'

module HelpDiscovery
  module Prevention
    ARMS = %w[baseline preventive corrective combined].freeze
    CORRECTIONS = %w[topic metadata documentation validation].to_h { |key| [key, 'reject'] }.freeze

    def self.configure(agent, arm)
      preventive = %w[preventive combined].include?(arm)
      actions = {'repair'=>'observe'}
      actions.merge!(CORRECTIONS) if %w[corrective combined].include?(arm)
      if preventive
        file = Path.setup(agent)['topics.json']
        topics = JSON.parse(file.read)
        topics.fetch('draft')['body'] = <<~TEXT.strip
          Use path_write with kind task and the bare task name as path. Start with module Labels on line zero.
          The contract specifies the task name and public input name independently.
          Use the task name for path, task and export. Use the public input name for input.
          Block arguments receive values in declaration order. For example, a task double with input count uses
          input :count, :integer, 'Count', nil, required: true
          task :double => :string do |count|
            (count * 2).to_s
          end
          export :double
          Close the module. Leave desc for the documentation edit.
        TEXT
        file.write JSON.pretty_generate(topics)
      end
      {'actions'=>actions, 'editing'=>preventive ? 'current' : 'original'}
    end

    def self.score(row, outcome)
      draft = outcome['final']
      success = if row[:status] == 'execution_failed'
                  nil
                elsif row[:status] != 'complete' || !row[:matched] || !outcome['legacy_unchanged']
                  false
                elsif !draft || !draft['syntax'] || draft['load_error'] || draft['timeout']
                  false
                elsif draft.key?('functional')
                  !!(draft['functional'] && draft['documentation'] && draft['legacy'])
                end
      row.fetch(:attempts, {}).each do |tool, metrics|
        metrics[:first_correct] = if !metrics[:first_accepted]
                                    false
                                  elsif tool == 'path_write'
                                    correctness(outcome['initial'])
                                  elsif tool == 'path_edit'
                                    correctness(outcome['first_edit'], documentation: true)
                                  else
                                    true
                                  end
      end
      row.merge(outcome: outcome, full_success: success)
    end

    def self.correctness(check, documentation: false)
      return nil unless check
      return false if !check['syntax'] || check['load_error'] || check['timeout']
      return nil unless check.key?('functional')
      check['functional'] && (!documentation || !!check['documentation'])
    end

    # Count one retry per inference responding to feedback or making a
    # spontaneous repair. A final rejection has no follow-up cost.
    def self.retries(rounds)
      rounds.each_with_index.count do |round, index|
        (index.positive? && rounds[index - 1]['feedback']) ||
          round.fetch('violations', []).any? { |v| v['rule'] == 'repair' && v['action'] == 'observe' }
      end
    end

    # Measure whole batches. A correct call in a rejected batch did not run.
    def self.attempts(rounds)
      tools = rounds.flat_map { |r| r.fetch('calls').map { |call| call.fetch('tool') } }.uniq
      tools.to_h do |tool|
        attempts = rounds.select { |r| r['calls'].any? { |c| c['tool'] == tool } }
        first = attempts.first.fetch('round')
        success = attempts.find { |r| r['accepted'] }
        [tool, {first_round: first, first_accepted: !!attempts.first['accepted'],
                rounds_to_acceptance: success && success.fetch('round') - first}]
      end
    end
  end
end
