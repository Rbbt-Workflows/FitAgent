require 'scout-ai'
require 'json'
require_relative 'route'

Workflow.require_workflow 'ScoutCoder'

module CodingAgent
  extend Workflow
  include_workflow ScoutCoder
  include_workflow AgentWorkflow
  clear_exports

  # A nested require can restore Workflow.workflows after loading the owner.
  # Use the same owner the Path engine resolved, even in that case.
  helper :managed_workflow do |name|
    owner = ScoutCoder.target_workflow
    raise ParameterException, 'Expected Labels' unless %w[Labels .].include?(name.to_s) && owner.to_s == 'Labels'
    owner
  end

  ARM = File.read(File.join(__dir__, 'arm')).strip
  POLICY = JSON.parse(File.read(File.join(__dir__, '../../route.json'))).freeze
  RECOVERY = POLICY.key?('actions')
  TOPICS = JSON.parse(File.read(File.join(__dir__, 'topics.json'))).freeze
  PATH_TOOLS = %w[path_kinds path_read path_write path_edit path_validate].freeze

  desc 'Search local help by question or keywords. Use * for the full index. Returns IDs and titles only.'
  input :query, :string, 'What do you need to know?', nil, required: true, nofile: true
  task :knowledge_search => :string do |query|
    words = query.downcase.scan(/[a-z_]+/).uniq
    hits = TOPICS.filter_map do |id, topic|
      terms = [id, *topic.values_at('title', 'keywords', 'kind')].join(' ').downcase.scan(/[a-z_]+/)
      score = (words & terms).size
      next unless score.positive? || query.strip == '*'
      [-score, id]
    end
    rows = hits.sort.map do |_, id|
      {id: id, kind: TOPICS[id]['kind'], title: TOPICS[id]['title']}
    end
    if rows.empty?
      'No match. Try * for the index.'
    elsif RECOVERY || %w[structured combined].include?(ARM)
      JSON.generate(rows)
    else
      rows.map { |row| "%{id} [%{kind}] %{title}" % row }.join("\n")
    end
  end

  desc 'Read a local help topic using its exact ID.'
  input :topic, :string, 'ID returned by knowledge_search', nil, required: true, nofile: true
  task :knowledge_read => :string do |topic|
    TOPICS.fetch(topic).fetch('body')
  end

  export_exec :task_inputs, :knowledge_search, :knowledge_read

  def self.roster
    engine = LLM::Agent.new
    engine.integrate_workflow_path_kinds(ScoutCoder, only: ['task'])
    tools = LLM.workflow_tools(self, [:task_inputs, :knowledge_search, :knowledge_read]).transform_keys(&:to_s)
    tools.each_value do |_, definition|
      [definition, definition[:function]].compact.each do |schema|
        schema[:parameters][:properties].delete_if { |key, _| %w[return_path save_as refresh].include?(key.to_s) }
      end
    end
    PATH_TOOLS.each { |name| tools[name] = engine.other_options.fetch(:tools).fetch(name) }
    if POLICY['editing']
      definition = tools.fetch('path_edit').last
      fields = definition.fetch(:parameters).fetch(:properties)
      if POLICY['editing'] == 'original'
        fields.fetch('selector')['description'] = 'Text selector. Supports line, character, or regexp selectors.'
        fields.fetch('replacement')['description'] = 'Replacement text.'
      elsif fields.fetch('replacement')['description'] == 'Replacement text.'
        raise 'Prevention study requires the updated Scout-AI path_edit schema'
      end
    end
    tools.delete('path_read') if RECOVERY || %w[narrow combined].include?(ARM)
    tools
  end

  chat_task :ask do
    phase = 'initialization'
    history = self.chat
    config = LLM.options(history)
    # Resolve explicitly so automatic workflow and Path tools cannot expand the roster.
    history.reject! { |m| %w[tool path_kind introduce association kb mcp socialize attachments].include?(m[:role].to_s) }
    tools = CodingAgent.roster
    File.write('initial.chat', Chat.print(history))
    File.write('tools.json', JSON.pretty_generate(tools.transform_values(&:last)))
    route = HelpRoute.new(JSON.parse(File.read('route.json')), tools)
    phase = 'harness'
    route.run(history, ARM) do |pending, prompt|
      phase = 'inference'
      response = LLM.ask(prompt, config.merge(agent: false, tools: pending, persist: false,
        previous_response: false, return_messages: true, return_tool_calls: true))
      phase = 'harness'
      response
    end
  rescue StandardError => error
    File.write('agent-failure.json', JSON.generate(phase: phase, class: error.class.name,
                                                  message: error.message, backtrace: error.backtrace))
    raise
  end
end
