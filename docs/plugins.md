# Claude and ChatGPT plugins

Both plugins use the Dabble Me MCP server (`https://dabble.me/mcp`, OAuth) and the same four skills.

| Path | Used by |
| --- | --- |
| `plugins/dabble-me/` | Claude. The directory reads this folder from `main` and scans it after merges. Its README is the public listing text. |
| `plugins/dabble-me-chatgpt/` | ChatGPT. The portable manifest, with review cases and release notes, its MCP config, and the README. |
| `script/package_chatgpt_plugin.sh` | Builds the ChatGPT upload from the Claude skills, the ChatGPT files, and the logo. |

Raise `version` in both manifests with every release, and keep the names and descriptions in step.

## What the Claude directory refuses

Once a plugin is live, an update that changes any text is refused automatically while the folder contains any of these, even in a file you didn't touch:

- images or fonts, including an icon
- web addresses, bare domains, or email addresses outside link fields such as `homepage` in `plugin.json` and `url` in `.mcp.json`
- the names of those files or fields in any other text, which also cancels their exemption
- code blocks, shell or install commands, package manager names, or variables such as `$TOKEN`
- names of settings, credentials, or agent files, hooks, or Claude Code options
- file names with an extension, such as `design.md`, which read as web addresses

`spec/lib/claude_plugin_text_spec.rb` checks for the common ones. `claude plugin validate --profile directory plugins/dabble-me` checks the format, but not these rules, and its advice to add an install line to the README would get the plugin refused. Changing `name` or `displayName` also needs an appeal.

See the [submission docs](https://claude.com/docs/plugins/submit.md) and the [developer portal](https://claude.ai/directory/manage).

## Updating the ChatGPT plugin

ChatGPT doesn't read this repo, so skill and listing changes need a manual upload. Changes to the MCP server's tools don't: OpenAI scans those daily. Run `script/package_chatgpt_plugin.sh`, then use Upload new version in the plugin portal, submit it for review, and publish it once approved. The current version stays live until then. Write the release notes against the version live in ChatGPT, which can be several releases behind Claude's.

## ChatGPT review materials

`plugins/dabble-me-chatgpt/plugin.json` holds five positive and three negative review cases (the directory requires exactly that many), the demo video, and release notes. Prepare the dated sample entries described in the cases first, run read cases before write cases, and give reviewer credentials only through the portal's secure fields.

[Public ChatGPT listing](https://chatgpt.com/plugins/plugin_asdk_app_6ac8451cdf78819190a3a26f21bfe561)
