module FitAgent
  # The caller decides which deviations are safe to observe. A rejection
  # interrupts the entire proposed batch before any callbacks run.
  class ExecutionPolicy
    class Divergence < StandardError; end
    class Rejected < Divergence; end

    def initialize(actions)
      @actions = actions
      unknown = actions.values - %w[abort reject observe assist]
      raise ArgumentError, "Unknown policy actions #{unknown}" unless unknown.empty?
    end

    def violation(event, rule, reason, advice: nil, observable: false)
      action = @actions.fetch(rule, 'abort')
      raise ArgumentError, "Unsafe observation: #{rule}" if action == 'observe' && !observable
      raise ArgumentError, "Missing assistance: #{rule}" if action == 'assist' && !advice
      entry = {rule: rule, action: action, reason: reason}
      (event[:violations] ||= []) << entry
      case action
      when 'abort' then raise Divergence, reason
      when 'observe' then return
      when 'assist' then entry[:advice] = advice
      end
      raise Rejected, [reason, entry[:advice]].compact.join("\n")
    end
  end
end
