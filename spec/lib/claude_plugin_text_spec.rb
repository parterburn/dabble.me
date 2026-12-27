# frozen_string_literal: true

require 'rails_helper'

# The Claude directory refuses updates to plugins/dabble-me while it holds any of these.
# See docs/plugins.md.
RSpec.describe 'Claude plugin text' do
  root = Rails.root.join('plugins/dabble-me')
  files = Dir.glob(root.join('**/*'), File::FNM_DOTMATCH).select { |path| File.file?(path) }
  texts = files.select { |path| path.end_with?('.md') }

  it 'ships only the manifest, the server config and Markdown' do
    others = (files - texts).map { |path| Pathname(path).relative_path_from(root).to_s }

    expect(others).to contain_exactly('.claude-plugin/plugin.json', '.mcp.json')
  end

  {
    'a web address, domain or file name' => %r{://|\b[\w-]+\.[a-z]{2,}\b}i,
    'code or a placeholder in angle brackets' => /`|<[^>]+>/,
    'a variable or character code' => /\$|&#?\w+;/,
    'a command or settings word' => /\b(install|download|npm|npx|pip|curl|bash|shell|credentials?|hooks?|plugin validate)\w*/i
  }.each do |label, pattern|
    it "has no text that reads as #{label}" do
      hits = texts.flat_map do |path|
        File.read(path).to_enum(:scan, pattern).map { "#{path}: #{Regexp.last_match(0)}" }
      end

      expect(hits).to be_empty
    end
  end
end
