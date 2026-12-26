# Optional local tools. FitAgent links this workflow when a staged chat
# requests it. Commands inherit the worker's filesystem permissions.
module MiniTools
  extend Workflow

  desc "Run a shell command in the current working directory and return its exit status, stdout and stderr"
  input :cmd, :string, "Shell command to execute (runs via bash -lc, 120s cap)", nil, required: true, nofile: true
  task :sh => :string do |cmd|
    require 'open3'
    require 'timeout'
    begin
      out, err, status = Timeout.timeout(120) do
        Open3.capture3("bash", "-lc", cmd)
      end
      "exit=#{status.exitstatus}\n--stdout--\n#{out}\n--stderr--\n#{err}"
    rescue Timeout::Error
      "exit=timeout\n--stdout--\n--stderr--\ncommand exceeded 120s: #{cmd}"
    end
  end

  def self.local_path(path)
    if path.to_s.lines.size > 1 || path.to_s.length > 4096 || path.to_s.empty?
      raise ParameterException, 'Expected a short single-line path'
    end
    File.expand_path(path)
  end

  desc "Read a text file and return its contents"
  input :path, :string, "Path of the file to read", nil, required: true, nofile: true
  task :read_file => :string do |path|
    Open.read(MiniTools.local_path(path), nofix: true, noz: true)
  end

  desc "Write a text file, creating parent directories as needed (creates or overwrites)"
  input :path, :string, "Path of the file to write", nil, required: true, nofile: true
  input :content, :text, "Full content to write", nil, required: true, nofile: true
  task :write_file => :string do |path, content|
    Open.write MiniTools.local_path(path), content
    "wrote #{content.bytesize} bytes to #{path}"
  end

  desc "List a directory, one entry per line, directories suffixed with /"
  input :path, :string, "Directory to list", ".", nofile: true
  task :list_dir => :string do |path|
    path = "." if path.nil? || path.to_s.strip.empty?
    raise "Not a directory: #{path}" unless File.directory?(path)
    root = Path.setup(File.expand_path(path))
    Dir.children(root).sort.map do |e|
      File.directory?(root[e]) ? "#{e}/" : e
    end.join("\n")
  end
end
