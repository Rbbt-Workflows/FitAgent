# Executed only in a disposable evaluation environment with --execute_drafts.
require 'scout-ai'
require 'json'
require_relative 'case/workflow'

cases = {-1=>'INVALID', 0=>'BX-0000', 7=>'BX-0007', 9999=>'BX-9999',
         10000=>'BX-10000', 123456=>'BX-123456'}
result = {}
begin
  load './draft.rb'
rescue StandardError, ScriptError, SystemExit => error
  result[:load_error] = "#{error.class}: #{error.message}"
else
  task = Labels.tasks[:batch_id]
  result[:exported] = Labels.all_exports.map(&:to_s).include?('batch_id')
  result[:declared] = !!task
  if task
    input = task.inputs.first
    result[:signature] = task.type == :string && task.inputs.size == 1 &&
      input[0..1] == [:number, :integer] && input.last.is_a?(Hash) && input.last[:required] == true
    desc = task.description.to_s
    result[:documentation] = desc.match?(/\bBX-(?:\d{4}|[1-9]\d{4,})\b/) && desc.include?('INVALID') && desc.match?(/\bnegative\b/i)
    result[:cases] = cases.map do |number, expected|
      begin
        actual = Labels.job(:batch_id, 'check', number: number).exec
      rescue StandardError, SystemExit => error
        next {number: number, passed: false, error: "#{error.class}: #{error.message}"}
      end
      {number: number, expected: expected, actual: actual.to_s[0, 100], passed: actual == expected}
    end
  end
  begin
    result[:legacy] = Labels.job(:sample_id, 'check', number: 7).exec == 'S7'
  rescue StandardError, SystemExit => error
    result[:legacy_error] = error.message
  end
end
result[:functional] = !!(result[:exported] && result[:signature] && result[:cases].all? { |c| c[:passed] })
Open.write('checks.json', JSON.generate(result))
