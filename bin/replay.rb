# Supply one or more local campaign Step
# result paths, each beside its extracted .files directory. Reads data only.
abort 'Usage: ruby bin/replay.rb CAMPAIGN.json [...]' if ARGV.empty?
require_relative '../workflow'

Run = Struct.new(:info)
FIELDS = %w[stop matched checks calls].freeze
errors = 0
ARGV.each do |path|
  path = Path.setup(File.expand_path(path))
  rows = JSON.parse(path.read).fetch('trials')
  abort "Empty campaign #{path}" if rows.empty?
  review = Path.setup("#{path}.files").review
  names = rows.each_index.map { |i| format('trial-%03d', i + 1) }
  abort "Missing or unexpected trials in #{review}" unless review.glob_names('trial-*').sort == names
  passed = 0
  names.each_with_index do |name, i|
    dir = review[name]
    expected = JSON.parse(dir['trial.json'].read)
    abort "Execution failure in #{dir} needs separate inspection" if expected['failure']
    boundary = JSON.parse(dir['boundary.json'].read, symbolize_names: true)
    messages = FitAgent.trial_messages(Run.new(boundary.merge(sandbox: dir)))
    rules = dir['rules.json']
    rules = review['rules.json'] unless File.file?(rules) # Round 5 shared rules
    report = FitAgent.trial_report(rules, messages, dir)
    actual = JSON.parse(JSON.generate(report))
    changed = FIELDS.reject { |key| actual.fetch(key) == expected.fetch(key) }
    changed << 'campaign matched' unless rows.fetch(i).fetch('matched') == actual.fetch('matched')
    if changed.empty?
      passed += 1
    else
      warn "#{dir} differs in #{changed.join(', ')}"
      errors += 1
    end
  end
  puts "#{path.basename}  #{passed}/#{rows.size} reports reproduced"
end
exit 1 unless errors.zero?
