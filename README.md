# vim-git-changes

A VSCode-style git Source Control panel for **Vim 9** — written entirely in
Vim9script with no external dependencies beyond `git` itself.

```
┌──────────────────────────────────────────┬─────────────────────────┐
│ Message (<C-s> to commit on 'main')      │                         │
│                                          │       diff view         │
│   main ↑1        <C-s> commit  <C-p> ... │                         │
├──────────────────────────────────────────┤                         │
│ SOURCE CONTROL                 ✓  ↻  ⇅ ? │                         │
│ ┌──────────────── ✓ Commit ─────────────┐│                         │
│                                          │                         │
│ ▾ STAGED CHANGES                    −  1 │                         │
│     foo.js src                      −  M │                         │
│ ▾ CHANGES                           +  2 │                         │
│     bar.js src                      +  M │                         │
│     new.js src                      +  U │                         │
└──────────────────────────────────────────┴─────────────────────────┘
```

<img width="640" height="441" alt="screen-recording-2026-05-18" src="https://github.com/user-attachments/assets/32bf36b9-fbb4-42e3-a75b-07ff8f8a375d" />


## Requirements

- **Vim 9.0+** (Vim9script — Neovim is not supported)
- `git` in `$PATH`
- *(optional)* `gh` CLI authenticated with `gh auth login`, for pull requests and AI messages
- *(optional)* `curl` for the Copilot API call

## Installation

**Native packages** (recommended):
```sh
mkdir -p ~/.vim/pack/plugins/start
git clone https://github.com/yourname/vim-git-changes \
    ~/.vim/pack/plugins/start/vim-git-changes
vim -u NONE -c 'helptags ~/.vim/pack/plugins/start/vim-git-changes/doc' -c q
```

**vim-plug:**
```vim
Plug 'yourname/vim-git-changes'
```

After installation run `:helptags ALL` once so `:help git-changes` works.

## Usage

Toggle the panel from any buffer inside a git repo:

```vim
:GitChanges
" or the default mapping:
<leader>gs
```

The sidebar opens on the left with the commit message area on top and the
file list below. The diff view appears in your main editing area when you
open a file.

---

### Commit panel *(top of sidebar)*

Write your commit message in the input box (grey placeholder text shows
when it's empty). Lines starting with `#` are stripped before committing.
After a commit the box clears and the panel stays open, like VSCode.

| Key | Mode | Action |
|-----|------|--------|
| `<CR>` | normal | Commit staged changes |
| `<C-s>` | normal / insert | Commit staged changes |
| `<C-p>` | normal / insert | Ask Copilot to draft the message |
| `<Tab>` / `q` | normal | Go back to the file list |

> **Auto-stage:** if nothing is staged when you commit, all changes are
> staged automatically (`git add -A`) before the commit runs. You can also
> stage selectively first using `S` or `s` in the file list.

---

### File list panel *(bottom of sidebar)*

| Key | Action |
|-----|--------|
| `<CR>` / click | Open the file's diff, or fold a section header |
| `s` | Stage file under cursor (`git add`) |
| `S` | Stage **all** changed files (`git add -A`) |
| `u` | Unstage file under cursor (`git restore --staged`) |
| `U` | Unstage **all** staged files |
| `<Tab>` / `cc` | Jump to the commit message panel |
| `P` | Open the pull request creation panel |
| `r` | Refresh the list |
| `q` | Close the panel |
| `?` | Show the keybinding popup |

Everything is clickable: the toolbar (commit, refresh, pull request, help),
the blue **Commit** button, the `+`/`−` next to each file (stage/unstage),
the `+`/`−` on a section header (stage/unstage all) and section headers
themselves (fold).

### Look

Files are coloured by status (modified yellow, added/untracked green,
deleted red and struck through) with their folder dimmed beside them.
With [vim-explorer](https://github.com/myneid/vim-explorer) installed you get
its file-type icons and the two sidebars match; the panel also plugs into its
activity bar (`:Dock git`). Colours are `hi default` groups named
`GitChanges*` (see `plugin/git_changes.vim`), so a colorscheme or your vimrc
can override any of them.

---

## Pull requests

Press `P` in the file list (or run `:GitPullRequest` from any buffer inside the repo) to open the PR creation panel.

```
┌─────────────────────────────────────────────────────────────────────────┐
│  PR TITLE+BODY   <CR>/<C-s> create PR   q cancel                        │
│                                                                          │
│  My feature title                                                        │
│                                                                          │
│  - First commit subject                                                  │
│  - Second commit subject                                                 │
│                                                                          │
│  # ──── FILES IN THIS PR (read-only below this line) ──────────────────  │
│  #   M  src/foo.js                                                       │
│  #   A  src/bar.js                                                       │
└─────────────────────────────────────────────────────────────────────────┘
```

- **Title** is the first line; **body** is everything above the `# ────` separator — both are editable.
- The read-only section shows every file changed between your branch and the base branch.
- `<CR>` / `<C-s>` runs `gh pr create` with your title and body.
- If a PR already exists for the branch the existing one is surfaced instead.

After the PR is created a panel appears:

```
  PULL REQUEST

  My feature title

  URL: https://github.com/user/repo/pull/42

  ──────────────────────────────────────
  Status: ready to merge

  <CR> / m  merge PR
  q         close this panel
```

| Key | Action |
|-----|--------|
| `<CR>` / `m` | Merge the PR (`gh pr merge --merge`) |
| `<C-p>` | Ask Copilot how to fix merge conflicts (opens advice buffer) |
| `q` | Close the panel |

**Requirements:** `gh` CLI authenticated (`gh auth login`) + an active GitHub Copilot subscription for `<C-p>`.

---

## GitHub Copilot commit messages

`<C-p>` in the commit panel:

1. Collects `git diff --staged` (falls back to `git diff` if nothing is staged)
2. Gets your GitHub auth token via `gh auth token`
3. Sends the diff (first 300 lines) to `api.githubcopilot.com/chat/completions`
4. Pastes the suggested message into the commit buffer

**Requirements:** `gh auth login` + an active GitHub Copilot subscription.

If it fails, the exact error from `gh` or the Copilot API is echoed so you
can see what went wrong.

---

## Configuration

```vim
" sidebar width in columns (default 42)
let g:git_changes_width = 50

" commit panel height in lines (default 8)
let g:git_changes_commit_height = 10

" PR creation panel height in lines (default 18)
let g:git_changes_pr_height = 24
```

### Custom toggle mapping

```vim
" suppress the default <leader>gs and use your own:
nmap <leader>gc <Plug>(GitChangesToggle)
```

### Colour overrides

The file list uses the `gitchangesfiles` filetype. Override any highlight group:

```vim
highlight GitChangesStagedFile   guifg=#98c379
highlight GitChangesUnstagedFile guifg=#e5c07b
highlight GitChangesStatusAdd    guifg=#98c379 gui=bold
highlight GitChangesStatusMod    guifg=#e5c07b gui=bold
highlight GitChangesStatusDel    guifg=#e06c75 gui=bold
```

Full list of groups: `:help git-changes-config`

---

## Status icons

| Icon | Meaning |
|------|---------|
| `M` | Modified |
| `A` | Added |
| `D` | Deleted |
| `R` | Renamed |
| `C` | Copied |
| `!` | Unmerged (conflict) |
| `?` | Untracked |

A file can appear under both STAGED and CHANGES if it has mixed staged/unstaged hunks.

---

## Commands

| Command | Description |
|---------|-------------|
| `:GitChanges` | Toggle the panel |
| `:GitChangesRefresh` | Re-run `git status` and redraw |
| `:GitPullRequest` | Open the PR creation panel (works from any buffer) |

The panel auto-refreshes on `BufWritePost` and `ShellCmdPost` while open.

## Full documentation

```vim
:help git-changes
```

## License

[The Unlicense](LICENSE) — public domain. Do whatever you want.
