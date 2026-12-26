# Run from the FitAgent checkout. Supply one or more local campaign Step
# result paths, each beside its extracted .files directory. Reads data only.
abort 'Usage: ruby replay-fitagent.rb CAMPAIGN.json [...]' if ARGV.empty?
require File.expand_path('workflow.rb', Dir.pwd)

Run = Struct.new(:info)
FIELDS = %w[stop matched checks calls].freeze
errors = 0
ARGV.each do |path|
  rows = JSON.parse(File.read(path)).fetch('trials')
  abort "Empty campaign #{path}" if rows.empty?
  review = File.join("#{path}.files", 'review')
  names = rows.each_index.map { |i| format('trial-%03d', i + 1) }
  abort "Missing or unexpected trials in #{review}" unless Dir.children(review).grep(/^trial-/).sort == names
  passed = 0
  names.each_with_index do |name, i|
    dir = File.join(review, name)
    expected = JSON.parse(File.read(File.join(dir, 'trial.json')))
    abort "Execution failure in #{dir} needs separate inspection" if expected['failure']
    boundary = JSON.parse(File.read(File.join(dir, 'boundary.json')), symbolize_names: true)
    messages = FitAgent.trial_messages(Run.new(boundary.merge(sandbox: dir)))
    rules = File.join(dir, 'rules.json')
    rules = File.join(review, 'rules.json') unless File.file?(rules) # Round 5 shared rules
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
  puts "#{File.basename(path)}  #{passed}/#{rows.size} reports reproduced"
end
exit 1 unless errors.zero?
