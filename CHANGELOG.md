## [0.5.0] - 2026-12-30

### 🚀 Features

- Add non-block spawn() form
- [**breaking**] Remove puppet_x/pty.rb file
- [**breaking**] Spawn() block form returns block result now
- Fix dead child behaviour
- Allow to catch dead child in a plan
- Accept a command line string in pty::spawn()
- Allow to set the echo timeout of type_in()
- Let other plan fibers run while waiting on a PTY
- Add env option to pty::spawn()
- Add encoding option to pty::spawn()

### 🐛 Bug Fixes

- Wait for possible input longer in type_in()
- [**breaking**] Bound PTY reads and keep replies in sync
- [**breaking**] Return exit codes and don't hang in close()
- [**breaking**] Never run the pty::spawn() command through a shell
- Don't report type_in() success after the child exit
- Handle pwp_until() options properly
- Notice a late prompt split between reads
- Handle undef options and lookahead prompts

### 📚 Documentation

- Regenerate REFERENCE.md
- Make the local shell examples work
- Fix the iDRAC example
- Note that string prompts are regular expressions
- Explain pwp_until() retries after a timeout

### 🎨 Styling

- Apply rubocop suggestions

### 🧪 Testing

- Add non-block pty::spawn() unit test

### ⚙️ Miscellaneous Tasks

- Update metadata.json
- Switch to VoxPupuli tooling
- Add .pmtignore and git-cliff config
