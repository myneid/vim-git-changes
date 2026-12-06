vim9script

# ── state (typed module-level vars so Vim9 can compile all def functions) ─────

var files_winid:   number = -1
var commit_winid:  number = -1
var files_bufnr:   number = -1
var commit_bufnr:  number = -1
var git_root:      string = ''
var changed_files: list<dict<string>> = []
var diff_source:   string = ''

var pr_create_winid: number = -1
var pr_create_bufnr: number = -1
var pr_panel_winid:  number = -1
var pr_panel_bufnr:  number = -1
var pr_url_store:    string = ''

# rendering state for the files panel
var rows:         dict<any>  = {}      # line -> {kind: 'file'|'section', ...}
var line_buttons: dict<any>  = {}      # line -> [{start, end, action}]
var collapsed:    dict<bool> = {}
var branch_info:  string = ''          # "main ↑1 ↓2"
var branch_name:  string = ''
var has_icons:    number = -1          # vim-explorer installed? (-1 = unknown)

# ── public API ────────────────────────────────────────────────────────────────

export def Toggle()
  if IsOpen()
    Close()
  else
    Open()
  endif
enddef

export def Refresh()
  if !IsOpen()
    return
  endif
  UpdateBranch()
  changed_files = ParseStatus(git_root)
  RenderFileList()
  # keep vim-explorer's activity-bar badge in step
  if exists('*explorer#dock#RefreshCount') || !empty(globpath(&rtp, 'autoload/explorer/dock.vim'))
    explorer#dock#RefreshCount()
  endif
enddef

export def PullRequest()
  OpenPRCreate()
enddef

# ── open / close ──────────────────────────────────────────────────────────────

def IsOpen(): bool
  return files_winid != -1 && win_id2win(files_winid) != 0
enddef

def Open()
  var root = FindGitRoot()
  if root == ''
    echohl WarningMsg | echo 'git-changes: not inside a git repository' | echohl None
    return
  endif
  git_root = root

  var sidebar_w = get(g:, 'git_changes_width', 42)
  var commit_h  = get(g:, 'git_changes_commit_height', 8)

  # ── file list: full-height left column ───────────────────────────────────
  # Create files panel first so the vertical resize only affects column width.
  noautocmd topleft vnew
  execute 'vertical resize ' .. sidebar_w
  files_winid = win_getid()
  files_bufnr = bufnr()
  SetupFilesBuffer()

  # ── commit panel: horizontal split above files ────────────────────────────
  # aboveleft new splits within the left column only — no global height change.
  noautocmd aboveleft new
  execute 'resize ' .. commit_h
  commit_winid = win_getid()
  commit_bufnr = bufnr()
  SetupCommitBuffer()

  win_gotoid(files_winid)
  UpdateBranch()
  changed_files = ParseStatus(root)
  RenderFileList()

  augroup GitChangesAuto
    autocmd!
    autocmd BufWritePost,ShellCmdPost,FocusGained * git_changes#Refresh()
    autocmd WinResized * if index(v:event.windows, files_winid) >= 0 | RenderFileList() | endif
  augroup END
enddef

def Close()
  augroup GitChangesAuto
    autocmd!
  augroup END
  for wid in [commit_winid, files_winid]
    if win_id2win(wid) != 0
      win_execute(wid, 'close')
    endif
  endfor
  files_winid  = -1
  commit_winid = -1
enddef

# ── buffer setup ──────────────────────────────────────────────────────────────

def SetupCommitBuffer()
  setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
  setlocal nonumber norelativenumber signcolumn=no foldcolumn=0 nolist
  setlocal wrap winfixwidth winfixheight textwidth=72
  setlocal filetype=gitcommit
  setlocal wincolor=GitChangesInput fillchars=eob:\ ,vert:\│
  setlocal statusline=%!git_changes#CommitStatus()
  w:airline_disabled = 1

  # <CR> in normal mode and <C-s> in both modes — <C-CR> doesn't survive terminals
  nnoremap <buffer><nowait> <CR>   <ScriptCmd>DoCommit()<CR>
  nnoremap <buffer><nowait> <C-s>  <ScriptCmd>DoCommit()<CR>
  inoremap <buffer><nowait> <C-s>  <Esc><ScriptCmd>DoCommit()<CR>
  nnoremap <buffer><nowait> <C-p>  <ScriptCmd>CopilotMessage()<CR>
  inoremap <buffer><nowait> <C-p>  <Esc><ScriptCmd>CopilotMessage()<CR>
  nnoremap <buffer><nowait> <Tab>  <ScriptCmd>win_gotoid(files_winid)<CR>
  nnoremap <buffer><nowait> q      <ScriptCmd>win_gotoid(files_winid)<CR>

  autocmd TextChanged,TextChangedI,InsertLeave <buffer> Placeholder()
  Placeholder()
  normal! gg
enddef

# Grey hint text in the empty message box, like VSCode's input placeholder.
def Placeholder()
  if commit_bufnr == -1 || !bufexists(commit_bufnr)
    return
  endif
  if empty(prop_type_get('gitchanges_placeholder'))
    prop_type_add('gitchanges_placeholder', {highlight: 'GitChangesPlaceholder'})
  endif
  prop_remove({type: 'gitchanges_placeholder', bufnr: commit_bufnr, all: true})
  const lines = getbufline(commit_bufnr, 1, '$')
  if len(lines) == 1 && lines[0] == ''
    const on = branch_name != '' ? $" on '{branch_name}'" : ''
    prop_add(1, 0, {type: 'gitchanges_placeholder', bufnr: commit_bufnr,
      text: $'Message (<C-s> to commit{on})'})
  endif
enddef

export def CommitStatus(): string
  const b = branch_info != '' ? '  ' .. Glyph('branch') .. ' ' .. branch_info : ''
  return '%#GitChangesStatus#' .. b .. '%=<C-s> commit  <C-p> copilot  %*'
enddef

export def FilesStatus(): string
  const n = len(changed_files)
  return '%#GitChangesStatus#  ' .. (n == 1 ? '1 change' : n .. ' changes') .. '%=? help  %*'
enddef

def SetupFilesBuffer()
  setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
  setlocal nonumber norelativenumber signcolumn=no foldcolumn=0 nolist
  setlocal nocursorline nowrap winfixwidth scrolloff=0
  setlocal filetype=gitchangesfiles
  setlocal wincolor=GitChangesNormal fillchars=eob:\ ,vert:\│
  setlocal statusline=%!git_changes#FilesStatus()
  w:airline_disabled = 1

  nnoremap <buffer><nowait> <CR>          <ScriptCmd>Activate()<CR>
  nnoremap <buffer><nowait> o             <ScriptCmd>Activate()<CR>
  nnoremap <buffer><nowait> <LeftRelease> <ScriptCmd>OnClick()<CR>
  nnoremap <buffer><nowait> s             <ScriptCmd>StageSelected()<CR>
  nnoremap <buffer><nowait> S             <ScriptCmd>StageAll()<CR>
  nnoremap <buffer><nowait> u             <ScriptCmd>UnstageSelected()<CR>
  nnoremap <buffer><nowait> U             <ScriptCmd>UnstageAll()<CR>
  nnoremap <buffer><nowait> r             <ScriptCmd>Refresh()<CR>
  nnoremap <buffer><nowait> cc            <ScriptCmd>FocusCommit()<CR>
  nnoremap <buffer><nowait> <Tab>         <ScriptCmd>FocusCommit()<CR>
  nnoremap <buffer><nowait> P             <ScriptCmd>OpenPRCreate()<CR>
  nnoremap <buffer><nowait> q             <ScriptCmd>Close()<CR>
  nnoremap <buffer><nowait> ?             <ScriptCmd>ShowHelp()<CR>
  autocmd CursorMoved <buffer> PaintCursor()
enddef

# ── git helpers ───────────────────────────────────────────────────────────────

def FindGitRoot(): string
  var dir = expand('%:p:h')
  # sidebars and scratch buffers (e.g. explorer://tree) aren't real folders
  if dir == '' || dir == '.' || &buftype != '' || !isdirectory(dir)
    dir = getcwd()
  endif
  var result = trim(system('git -C ' .. shellescape(dir) .. ' rev-parse --show-toplevel 2>/dev/null'))
  return v:shell_error == 0 ? result : ''
enddef

def ParseStatus(root: string): list<dict<string>>
  var raw = systemlist('git -C ' .. shellescape(root) .. ' status --porcelain=v1 2>/dev/null')
  var result: list<dict<string>> = []
  for ln in raw
    if len(ln) < 4
      continue
    endif
    var xy   = ln[0 : 1]
    var path = ln[3 : ]
    if stridx(path, ' -> ') != -1
      path = split(path, ' -> ')[1]
    endif
    var icon = StatusIcon(xy)
    if xy[0] != ' ' && xy[0] != '?'
      result->add({xy: xy, staged: 'staged',   path: path, icon: icon})
    endif
    if xy[1] != ' '
      result->add({xy: xy, staged: 'unstaged', path: path, icon: icon})
    endif
  endfor
  return result
enddef

def StatusIcon(xy: string): string
  var tbl = {M: 'M', A: 'A', D: 'D', R: 'R', C: 'C', U: '!', '?': '?'}
  var ch = xy[0] != ' ' && xy[0] != '?' ? xy[0] : xy[1]
  return get(tbl, ch, '·')
enddef

# ── rendering ─────────────────────────────────────────────────────────────────

# Icons and colours follow vim-explorer when it's installed, so the two
# sidebars look alike; otherwise plain symbols.
def HasIcons(): bool
  if has_icons == -1
    has_icons = empty(globpath(&rtp, 'autoload/explorer/icons.vim')) ? 0 : 1
  endif
  return has_icons == 1
enddef

def Nerd(): bool
  return HasIcons() && explorer#icons#Style() == 'nerd'
enddef

const nerd_glyphs = {check: "", refresh: "", pr: "",
  help: "", branch: "", stage: "", unstage: ""}
const plain_glyphs = {check: '✓', refresh: '↻', pr: '⇅',
  help: '?', branch: '⎇', stage: '+', unstage: '−'}

def Glyph(name: string): string
  return Nerd() ? nerd_glyphs[name] : plain_glyphs[name]
enddef

def Chevron(open: bool): string
  return HasIcons() ? explorer#icons#Chevron(open) : (open ? '▾' : '▸')
enddef

def FileIcon(name: string, isdir: bool): list<string>
  if !HasIcons()
    return [isdir ? '▸' : '•', 'GitChangesDim']
  endif
  if isdir
    const g = explorer#icons#Folder(false)
    return [g != '' ? g : '▸', 'ExplorerFolder']
  endif
  return explorer#icons#ForFile(name)
enddef

const letter_groups = {M: 'GitChangesModified', A: 'GitChangesAdded', U: 'GitChangesAdded',
  D: 'GitChangesDeleted', R: 'GitChangesRenamed', C: 'GitChangesRenamed', '!': 'GitChangesConflict'}

def Letter(f: dict<string>): string
  const ch = f.staged == 'staged' ? f.xy[0] : f.xy[1]
  if f.xy == '??'
    return 'U'
  elseif f.xy[0] == 'U' || f.xy[1] == 'U' || f.xy == 'AA' || f.xy == 'DD'
    return '!'
  endif
  return ch
enddef

def Push(b: dict<any>, text: string, group: string)
  if group != '' && text != ''
    add(b.props, [len(b.text) + 1, len(text), group])
  endif
  b.text ..= text
enddef

def Pad(b: dict<any>, width: number, right: number)
  const n = width - strdisplaywidth(b.text) - right
  if n > 0
    b.text ..= repeat(' ', n)
  endif
enddef

def Button(b: dict<any>, glyph: string, action: string, group: string)
  const seg = ' ' .. glyph .. ' '
  add(b.buttons, {start: len(b.text) + 1, end: len(b.text) + len(seg), action: action})
  Push(b, seg, group)
enddef

def Trunc(s: string, w: number): string
  if strdisplaywidth(s) <= w
    return s
  endif
  if w <= 1
    return w == 1 ? '…' : ''
  endif
  var t = s
  while strdisplaywidth(t) > w - 1 && t != ''
    t = strcharpart(t, 0, strchars(t) - 1)
  endwhile
  return t .. '…'
enddef

def NewLine(): dict<any>
  return {text: '', props: [], buttons: []}
enddef

def UpdateBranch()
  const g = 'git -C ' .. shellescape(git_root)
  branch_name = trim(system(g .. ' rev-parse --abbrev-ref HEAD 2>/dev/null'))
  branch_info = branch_name
  const counts = split(trim(system(g .. ' rev-list --left-right --count @{u}...HEAD 2>/dev/null')))
  if v:shell_error == 0 && len(counts) == 2
    if counts[1] != '0'
      branch_info ..= ' ↑' .. counts[1]
    endif
    if counts[0] != '0'
      branch_info ..= ' ↓' .. counts[0]
    endif
  endif
enddef

def SectionLines(id: string, title: string, files: list<dict<string>>,
    width: number, out: list<dict<any>>)
  const open = !get(collapsed, id, false)
  var h = NewLine()
  Push(h, ' ' .. Chevron(open) .. ' ', 'GitChangesChevron')
  Push(h, title, 'GitChangesSection')
  const badge = ' ' .. len(files) .. ' '
  const act = id == 'staged' ? ['unstage', 'UnstageAll'] : ['stage', 'StageAll']
  Pad(h, width, 3 + strdisplaywidth(badge) + 1)
  Button(h, Glyph(act[0]), act[1], 'GitChangesAction')
  Push(h, badge, 'GitChangesCount')
  h.row = {kind: 'section', id: id}
  add(out, h)
  if !open
    return
  endif
  for f in files
    var b = NewLine()
    const isdir = f.path[-1 :] == '/'
    const path = isdir ? f.path[: -2] : f.path
    const name = fnamemodify(path, ':t')
    var dir = fnamemodify(path, ':h')
    dir = dir == '.' ? '' : dir
    const letter = Letter(f)
    const lgroup = get(letter_groups, letter, 'GitChangesDim')
    Push(b, '   ', '')
    const ic = FileIcon(name, isdir)
    Push(b, ic[0] .. ' ', ic[1])
    const right = 7   # " + " action and " M " letter, plus a gap
    const avail = width - strdisplaywidth(b.text) - right
    const shown_name = Trunc(name, avail)
    Push(b, shown_name, letter == 'D' ? 'GitChangesDeletedName' : lgroup)
    const dir_room = avail - strdisplaywidth(shown_name) - 1
    if dir != '' && dir_room > 2
      Push(b, ' ' .. Trunc(dir, dir_room), 'GitChangesDim')
    endif
    Pad(b, width, 6)
    if f.staged == 'staged'
      Button(b, Glyph('unstage'), 'UnstageFile', 'GitChangesAction')
    else
      Button(b, Glyph('stage'), 'StageFile', 'GitChangesAction')
    endif
    Push(b, ' ' .. letter .. ' ', lgroup)
    b.row = {kind: 'file', f: f}
    add(out, b)
  endfor
enddef

def PropType(group: string): string
  const name = 'gitchanges_' .. group
  if empty(prop_type_get(name))
    prop_type_add(name, {highlight: group, combine: true,
      priority: group == 'GitChangesCursor' ? 1 : group == 'GitChangesButton' ? 2 : 10})
  endif
  return name
enddef

def RenderFileList()
  if win_id2win(files_winid) == 0
    return
  endif
  const width = winwidth(files_winid)
  var staged   = copy(changed_files)->filter((_, f) => f.staged == 'staged')
  var unstaged = copy(changed_files)->filter((_, f) => f.staged == 'unstaged')

  var built: list<dict<any>> = []
  # title + toolbar
  var t = NewLine()
  var bw = 0
  for g in ['check', 'refresh', 'pr', 'help']
    bw += strdisplaywidth(' ' .. Glyph(g) .. ' ')
  endfor
  Push(t, ' ' .. Trunc('SOURCE CONTROL', width - bw - 2), 'GitChangesTitle')
  Pad(t, width, bw)
  Button(t, Glyph('check'), 'DoCommit', 'GitChangesToolbar')
  Button(t, Glyph('refresh'), 'Refresh', 'GitChangesToolbar')
  Button(t, Glyph('pr'), 'OpenPRCreate', 'GitChangesToolbar')
  Button(t, Glyph('help'), 'ShowHelp', 'GitChangesToolbar')
  add(built, t)

  # the blue Commit button
  var c = NewLine()
  const label = Glyph('check') .. (empty(staged) && !empty(unstaged) ? ' Commit All' : ' Commit')
  const inner = width - 2
  const lpad = max([(inner - strdisplaywidth(label)) / 2, 0])
  Push(c, ' ', '')
  const btn = repeat(' ', lpad) .. label .. repeat(' ', max([inner - lpad - strdisplaywidth(label), 0]))
  add(c.buttons, {start: 2, end: 1 + len(btn), action: 'DoCommit'})
  Push(c, btn, 'GitChangesButton')
  add(built, c)
  add(built, NewLine())

  if empty(changed_files)
    var e = NewLine()
    Push(e, '   No changes. Working tree clean.', 'GitChangesDim')
    add(built, e)
  else
    if !empty(staged)
      SectionLines('staged', 'STAGED CHANGES', staged, width, built)
    endif
    SectionLines('changes', 'CHANGES', unstaged, width, built)
  endif

  rows = {}
  line_buttons = {}
  var lines: list<string> = []
  var props: list<list<any>> = []
  var ln = 0
  for b in built
    ln += 1
    add(lines, b.text)
    for p in b.props
      add(props, [ln, p[0], p[1], p[2]])
    endfor
    if has_key(b, 'row')
      rows[ln] = b.row
    endif
    if !empty(b.buttons)
      line_buttons[ln] = b.buttons
    endif
  endfor

  setbufvar(files_bufnr, '&modifiable', 1)
  silent setbufline(files_bufnr, 1, lines)
  silent deletebufline(files_bufnr, len(lines) + 1, '$')
  setbufvar(files_bufnr, '&modifiable', 0)
  prop_clear(1, len(lines), {bufnr: files_bufnr})
  for p in props
    prop_add(p[0], p[1], {length: p[2], type: PropType(p[3]), bufnr: files_bufnr})
  endfor
  PaintCursor()
  Placeholder()
enddef

def PaintCursor()
  if win_id2win(files_winid) == 0
    return
  endif
  const tp = PropType('GitChangesCursor')
  prop_remove({type: tp, bufnr: files_bufnr, all: true})
  const lnum = line('.', files_winid)
  if has_key(rows, lnum)
    prop_add(lnum, 1, {type: tp, bufnr: files_bufnr, length: len(getbufline(files_bufnr, lnum)[0])})
  endif
enddef

def RowAtCursor(): dict<any>
  return get(rows, line('.'), {})
enddef

def Activate()
  const r = RowAtCursor()
  if empty(r)
    if line('.') == 2
      DoCommit()
    endif
    return
  endif
  if r.kind == 'section'
    collapsed[r.id] = !get(collapsed, r.id, false)
    RenderFileList()
  else
    ShowDiff(r.f)
  endif
enddef

def RunAction(name: string)
  if name == 'DoCommit'
    DoCommit()
  elseif name == 'Refresh'
    Refresh()
  elseif name == 'OpenPRCreate'
    OpenPRCreate()
  elseif name == 'ShowHelp'
    ShowHelp()
  elseif name == 'StageAll'
    StageAll()
  elseif name == 'UnstageAll'
    UnstageAll()
  endif
enddef

def OnClick()
  const pos = getmousepos()
  if pos.winid != files_winid
    return
  endif
  for b in get(line_buttons, pos.line, [])
    if pos.column >= b.start && pos.column <= b.end
      const f = get(rows, pos.line, {})->get('f', {})
      if b.action == 'StageFile' && !empty(f)
        GitPath('add', f.path)
      elseif b.action == 'UnstageFile' && !empty(f)
        GitPath('restore --staged', f.path)
      else
        RunAction(b.action)
      endif
      return
    endif
  endfor
  Activate()
enddef

def GitPath(cmd: string, path: string)
  system('git -C ' .. shellescape(git_root) .. ' ' .. cmd .. ' -- ' .. shellescape(path))
  Refresh()
enddef

# ── actions ───────────────────────────────────────────────────────────────────

def FileAtCursor(): dict<string>
  const r = RowAtCursor()
  return get(r, 'kind', '') == 'file' ? r.f : {}
enddef

def OpenSelectedDiff()
  var f = FileAtCursor()
  if empty(f)
    return
  endif
  ShowDiff(f)
enddef

def ShowDiff(f: dict<string>)
  # Show the diff in an editor window: a normal file buffer, or the diff
  # buffer we used last time. Skip sidebars (file trees, activity bars, the
  # quickfix list) — they are scratch buffers and may refuse other buffers.
  var target: number = -1
  for info in getwininfo()->filter((_, i) => i.tabnr == tabpagenr())
    var wid: number = info.winid
    if wid == files_winid || wid == commit_winid || getwinvar(wid, '&winfixbuf')
      continue
    endif
    var bt = getbufvar(info.bufnr, '&buftype')
    if bt == '' || bufname(info.bufnr) == '__GitDiff__'
      target = wid
      break
    endif
  endfor

  if target == -1
    win_gotoid(files_winid)
    noautocmd rightbelow vnew
    target = win_getid()
  endif

  win_gotoid(target)

  # staged file → show cached diff first; unstaged → HEAD diff first
  var cmd_cached = 'git -C ' .. shellescape(git_root) .. ' diff --cached -- ' .. shellescape(f.path) .. ' 2>/dev/null'
  var cmd_head   = 'git -C ' .. shellescape(git_root) .. ' diff HEAD -- '     .. shellescape(f.path) .. ' 2>/dev/null'
  var diff_out: list<string> = []
  if f.staged == 'staged'
    diff_out = systemlist(cmd_cached)
    if empty(diff_out)
      diff_out = systemlist(cmd_head)
    endif
  else
    diff_out = systemlist(cmd_head)
    if empty(diff_out)
      diff_out = systemlist(cmd_cached)
    endif
  endif

  # reuse an existing __GitDiff__ window, or create a fresh buffer
  var bname    = '__GitDiff__'
  var diff_buf = bufnr(bname)
  if diff_buf != -1 && bufwinnr(diff_buf) != -1
    execute 'buffer ' .. diff_buf
  else
    noautocmd enew
    execute 'silent! file ' .. bname
  endif

  setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
  setlocal filetype=diff modifiable noreadonly

  # build content list then write it in one shot
  var content: list<string> = ['  Diff: ' .. f.path, '']
  if empty(diff_out)
    content->add('  (no diff — file may be untracked or already clean)')
  else
    content->extend(diff_out)
  endif
  setline(1, content)
  deletebufline(bufnr(), len(content) + 1, line('$'))

  setlocal nomodifiable
  normal! gg
  diff_source = f.path

  win_gotoid(files_winid)
enddef

def StageSelected()
  var f = FileAtCursor()
  if empty(f)
    return
  endif
  system('git -C ' .. shellescape(git_root) .. ' add -- ' .. shellescape(f.path))
  Refresh()
enddef

def UnstageSelected()
  var f = FileAtCursor()
  if empty(f)
    return
  endif
  system('git -C ' .. shellescape(git_root) .. ' restore --staged -- ' .. shellescape(f.path))
  Refresh()
enddef

def FocusCommit()
  if win_id2win(commit_winid) != 0
    win_gotoid(commit_winid)
    startinsert!
  endif
enddef

def DoCommit()
  if win_id2win(commit_winid) == 0
    return
  endif
  var lines = getbufline(commit_bufnr, 1, '$')
    ->filter((_, l) => l !~ '^\s*#')

  while !empty(lines) && trim(lines[0])  == '' | remove(lines, 0)  | endwhile
  while !empty(lines) && trim(lines[-1]) == '' | remove(lines, -1) | endwhile

  if empty(lines)
    FocusCommit()
    echohl WarningMsg | echo 'git-changes: type a commit message first' | echohl None
    return
  endif

  # Auto-stage everything if nothing is staged yet
  var has_staged = trim(system(
    'git -C ' .. shellescape(git_root) .. ' diff --cached --name-only 2>/dev/null'
  )) != ''
  if !has_staged
    system('git -C ' .. shellescape(git_root) .. ' add -A')
  endif

  var tmp = tempname()
  writefile(lines, tmp)
  var out = system('git -C ' .. shellescape(git_root) .. ' commit -F ' .. shellescape(tmp))
  delete(tmp)

  if v:shell_error != 0
    echohl ErrorMsg | echo 'git-changes: commit failed — ' .. trim(out) | echohl None
    return
  endif

  echo 'git-changes: committed!'
  var branch = system('git -C ' .. shellescape(git_root) .. ' rev-parse --abbrev-ref HEAD')->trim()
  var answer = input('git-changes: push to origin/' .. branch .. '? [y/N] ')
  redraw
  if answer =~? '^y'
    echo 'git-changes: pushing...'
    var push_out = system('git -C ' .. shellescape(git_root) .. ' push origin ' .. shellescape(branch))
    if v:shell_error != 0
      echohl ErrorMsg | echo 'git-changes: push failed — ' .. trim(push_out) | echohl None
    else
      echo 'git-changes: pushed!'
    endif
  endif
  # like VSCode: clear the message and stay open
  setbufvar(commit_bufnr, '&modifiable', 1)
  deletebufline(commit_bufnr, 1, '$')
  Refresh()
  win_gotoid(files_winid)
enddef

def StageAll()
  system('git -C ' .. shellescape(git_root) .. ' add -A')
  Refresh()
enddef

def UnstageAll()
  system('git -C ' .. shellescape(git_root) .. ' restore --staged -- .')
  Refresh()
enddef

# ── copilot commit message ────────────────────────────────────────────────────

def CopilotMessage()
  var diff = system('git -C ' .. shellescape(git_root) .. ' diff --staged 2>/dev/null')
  if trim(diff) == ''
    diff = system('git -C ' .. shellescape(git_root) .. ' diff 2>/dev/null')
  endif
  if trim(diff) == ''
    echohl WarningMsg | echo 'git-changes (copilot): nothing to diff' | echohl None
    return
  endif

  redraw | echo 'git-changes: asking Copilot...'

  # Step 1 — get the gh auth token (works for all account types)
  var token = trim(system('gh auth token 2>&1'))
  if v:shell_error != 0
    echohl ErrorMsg | echo 'git-changes (copilot): ' .. token | echohl None
    return
  endif

  # Step 2 — call the Copilot chat completions endpoint
  var short_diff = split(diff, "\n")[: 300]->join("\n")
  var payload = json_encode({
    model: 'gpt-4o',
    messages: [{role: 'user', content:
      "Write a concise git commit message (imperative mood, max 72 chars subject line)."
      .. " Reply with ONLY the commit message, no explanation.\n\nDiff:\n" .. short_diff}],
    max_tokens: 100,
    temperature: 0.2,
  })

  var tmp = tempname()
  writefile([payload], tmp)
  # Use copilot-cli integration headers so the request is treated as a CLI call
  var resp = system(
    'curl -s -X POST https://api.githubcopilot.com/chat/completions'
    .. ' -H ' .. shellescape('Authorization: Bearer ' .. token)
    .. ' -H "Content-Type: application/json"'
    .. ' -H "Copilot-Integration-Id: copilot-cli"'
    .. ' -H "editor-version: gh-copilot/1.0.0"'
    .. ' -d @' .. shellescape(tmp)
  )
  delete(tmp)

  if trim(resp) == ''
    echohl ErrorMsg | echo 'git-changes (copilot): no response — check network' | echohl None
    return
  endif

  # Step 3 — parse and paste the message; surface any API-level error
  try
    var parsed = json_decode(resp)
    if type(parsed) == v:t_dict && has_key(parsed, 'message')
      echohl ErrorMsg | echo 'git-changes (copilot): ' .. parsed.message | echohl None
      return
    endif
    var msg = trim(parsed.choices[0].message.content)
    if msg == ''
      echohl WarningMsg | echo 'git-changes (copilot): empty response' | echohl None
      return
    endif
    if win_id2win(commit_winid) == 0
      return
    endif
    win_gotoid(commit_winid)
    setbufline(commit_bufnr, 1, split(msg, "\n"))
    startinsert!
  catch
    echohl ErrorMsg | echo 'git-changes (copilot): ' .. resp[: 200] | echohl None
  endtry
enddef

# ── help ──────────────────────────────────────────────────────────────────────

def ShowHelp()
  const lines = [
    ' Source Control', '',
    '  <CR> / click  open diff (or fold a section)',
    '  +  /  s       stage file        S  stage all',
    '  −  /  u       unstage file      U  unstage all',
    '  r             refresh',
    '  <Tab> / cc    write commit message',
    '  P             create pull request',
    '  q             close',
    '',
    ' Commit message',
    '  <C-s>         commit (<CR> in normal mode)',
    '  <C-p>         Copilot: generate message',
    '  <Tab> / q     back to the file list',
    '',
    ' Nothing staged? Commit stages everything first.',
  ]
  popup_create(lines, {
    pos: 'center', border: [], padding: [0, 1, 0, 1],
    borderchars: ['─', '│', '─', '│', '╭', '╮', '╯', '╰'],
    highlight: 'GitChangesPopup', borderhighlight: ['GitChangesPopupBorder'],
    filter: (id, _) => {
      popup_close(id)
      return true
    },
    mapping: false,
  })
enddef

# ── PR create ─────────────────────────────────────────────────────────────────

def PRBaseBranch(root: string): string
  var base = trim(system('gh repo view --json defaultBranchRef --jq .defaultBranchRef.name 2>/dev/null'))
  if base == '' || v:shell_error != 0
    base = trim(system('git -C ' .. shellescape(root)
      .. ' symbolic-ref refs/remotes/origin/HEAD --short 2>/dev/null'))
    base = substitute(base, '^origin/', '', '')
  endif
  return base != '' ? base : 'main'
enddef

def OpenPRCreate()
  var root = git_root != '' ? git_root : FindGitRoot()
  if root == ''
    echohl WarningMsg | echo 'git-changes: not inside a git repository' | echohl None
    return
  endif
  git_root = root

  var base   = PRBaseBranch(root)
  var branch = trim(system('git -C ' .. shellescape(root) .. ' rev-parse --abbrev-ref HEAD 2>/dev/null'))

  # title: first commit subject between base and HEAD
  var title = trim(system(
    'git -C ' .. shellescape(root)
    .. ' log origin/' .. shellescape(base) .. '..' .. shellescape(branch)
    .. ' --reverse --pretty=format:%s 2>/dev/null | head -1'
  ))
  if title == ''
    title = substitute(branch, '[_/-]', ' ', 'g')
  endif

  # body: one bullet per commit subject (single-quoted format to avoid glob expansion)
  var commit_lines = systemlist(
    'git -C ' .. shellescape(root)
    .. ' log origin/' .. shellescape(base) .. '..' .. shellescape(branch)
    .. " --reverse '--pretty=tformat:- %s' 2>/dev/null"
  )

  # files changed between base and HEAD (shown as read-only info)
  var file_lines = systemlist(
    'git -C ' .. shellescape(root)
    .. ' diff --name-status origin/' .. shellescape(base) .. '..' .. shellescape(branch)
    .. ' 2>/dev/null'
  )
  if empty(file_lines)
    # fallback: uncommitted changes vs local base
    file_lines = systemlist(
      'git -C ' .. shellescape(root)
      .. ' diff --name-status ' .. shellescape(base) .. ' 2>/dev/null'
    )
  endif

  # assemble buffer content
  var content: list<string> = [title, '']
  if !empty(commit_lines)
    content->extend(commit_lines)
    content->add('')
  endif
  content->add('# ──── FILES IN THIS PR (read-only below this line) ──────────────────────────')
  if empty(file_lines)
    content->add('#   (no file changes detected between ' .. base .. ' and ' .. branch .. ')')
  else
    for fl in file_lines
      content->add('#   ' .. fl)
    endfor
  endif

  # open buffer at the bottom
  if win_id2win(pr_create_winid) != 0
    win_execute(pr_create_winid, 'close')
  endif
  noautocmd botright new
  var panel_h = get(g:, 'git_changes_pr_height', 18)
  execute 'resize ' .. panel_h
  pr_create_winid = win_getid()
  pr_create_bufnr = bufnr()
  SetupPRCreateBuffer(content)
enddef

def SetupPRCreateBuffer(content: list<string>)
  setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
  setlocal nonumber norelativenumber signcolumn=no
  setlocal wrap winfixheight textwidth=72
  setlocal filetype=markdown
  setlocal statusline=\ PR\ TITLE+BODY\ \ \ <CR>/<C-s>\ create\ PR\ \ q\ cancel

  nnoremap <buffer><nowait> <CR>   <ScriptCmd>DoCreatePR()<CR>
  nnoremap <buffer><nowait> <C-s>  <ScriptCmd>DoCreatePR()<CR>
  inoremap <buffer><nowait> <C-s>  <Esc><ScriptCmd>DoCreatePR()<CR>
  nnoremap <buffer><nowait> q      <ScriptCmd>ClosePRCreate()<CR>

  setbufline(pr_create_bufnr, 1, content)
  deletebufline(pr_create_bufnr, len(content) + 1, '$')
  normal! gg
  startinsert!
enddef

def ClosePRCreate()
  if win_id2win(pr_create_winid) != 0
    win_execute(pr_create_winid, 'close')
  endif
  pr_create_winid = -1
enddef

def DoCreatePR()
  if win_id2win(pr_create_winid) == 0
    return
  endif

  # collect editable lines — everything above the separator comment
  var all_lines = getbufline(pr_create_bufnr, 1, '$')
  var editable: list<string> = []
  for ln in all_lines
    if ln =~# '^# ────'
      break
    endif
    editable->add(ln)
  endfor

  while !empty(editable) && trim(editable[0])  == '' | remove(editable, 0)  | endwhile
  while !empty(editable) && trim(editable[-1]) == '' | remove(editable, -1) | endwhile

  if empty(editable)
    echohl WarningMsg | echo 'git-changes: PR title cannot be empty' | echohl None
    return
  endif

  var title      = editable[0]
  var body_lines = editable[1 : ]
  while !empty(body_lines) && trim(body_lines[0]) == '' | remove(body_lines, 0) | endwhile
  var body = join(body_lines, "\n")

  redraw | echo 'git-changes: creating PR...'

  var tmp_body = tempname()
  writefile(split(body, "\n"), tmp_body)
  var out = trim(system(
    'gh pr create'
    .. ' --title ' .. shellescape(title)
    .. ' --body-file ' .. shellescape(tmp_body)
    .. ' 2>&1'
  ))
  delete(tmp_body)

  if v:shell_error != 0
    # PR may already exist — grab its URL and continue
    if out =~# 'already exists'
      var existing = trim(system('gh pr view --json url --jq .url 2>/dev/null'))
      if existing != ''
        ClosePRCreate()
        echo 'git-changes: PR already exists'
        OpenPRPanel(existing)
        return
      endif
    endif
    echohl ErrorMsg | echo 'git-changes: gh pr create failed — ' .. out | echohl None
    return
  endif

  # gh pr create prints the URL as its last line
  var url = ''
  for ln in reverse(split(out, "\n"))
    if ln =~# '^https://'
      url = ln
      break
    endif
  endfor

  ClosePRCreate()
  echo 'git-changes: PR created! ' .. url
  if url != ''
    OpenPRPanel(url)
  endif
enddef

# ── PR panel ──────────────────────────────────────────────────────────────────

def OpenPRPanel(url: string)
  if win_id2win(pr_panel_winid) != 0
    win_execute(pr_panel_winid, 'close')
  endif

  pr_url_store = url

  noautocmd botright new
  execute 'resize 14'
  pr_panel_winid = win_getid()
  pr_panel_bufnr = bufnr()

  setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
  setlocal nonumber norelativenumber signcolumn=no
  setlocal nowrap winfixheight
  setlocal statusline=\ PULL\ REQUEST

  nnoremap <buffer><nowait> <CR>   <ScriptCmd>DoMergePR()<CR>
  nnoremap <buffer><nowait> m      <ScriptCmd>DoMergePR()<CR>
  nnoremap <buffer><nowait> <C-p>  <ScriptCmd>CopilotPRFix()<CR>
  nnoremap <buffer><nowait> q      <ScriptCmd>ClosePRPanel()<CR>

  RenderPRPanel(url, 'Checking merge status...')

  # query merge state and re-render
  var info = trim(system(
    'gh pr view ' .. shellescape(url)
    .. ' --json mergeable,mergeStateStatus,title'
    .. ' --jq "[.mergeable,.mergeStateStatus,.title]|join(\"|\")"'
    .. ' 2>/dev/null'
  ))

  var mergeable = 'UNKNOWN'
  var state     = ''
  var pr_title  = ''
  if info != ''
    var parts = split(info, '|')
    if len(parts) >= 1 | mergeable = parts[0] | endif
    if len(parts) >= 2 | state     = parts[1] | endif
    if len(parts) >= 3 | pr_title  = join(parts[2 :], '|') | endif
  endif

  RenderPRPanel(url, '', mergeable, state, pr_title)
enddef

def RenderPRPanel(url: string, status_msg: string,
    mergeable: string = '', state: string = '', pr_title: string = '')
  if win_id2win(pr_panel_winid) == 0
    return
  endif

  var lines: list<string> = []
  lines->add('  PULL REQUEST')
  lines->add('')
  if pr_title != ''
    lines->add('  ' .. pr_title)
    lines->add('')
  endif
  lines->add('  URL: ' .. url)
  lines->add('')
  lines->add('  ' .. repeat('─', 38))

  if status_msg != ''
    lines->add('  ' .. status_msg)
  elseif mergeable == 'MERGEABLE'
    lines->add('  Status: ready to merge')
    lines->add('')
    lines->add('  <CR> / m  merge PR')
  elseif mergeable == 'CONFLICTING'
    lines->add('  Status: has conflicts — cannot auto-merge')
    lines->add('')
    lines->add('  <C-p>  ask Copilot how to fix conflicts')
  else
    var display = state != '' ? state : mergeable
    lines->add('  Status: ' .. tolower(display))
    lines->add('')
    lines->add('  <CR> / m  attempt merge')
  endif

  lines->add('')
  lines->add('  q  close this panel')

  setbufvar(pr_panel_bufnr, '&modifiable', 1)
  setbufline(pr_panel_bufnr, 1, lines)
  deletebufline(pr_panel_bufnr, len(lines) + 1, '$')
  setbufvar(pr_panel_bufnr, '&modifiable', 0)
enddef

def ClosePRPanel()
  if win_id2win(pr_panel_winid) != 0
    win_execute(pr_panel_winid, 'close')
  endif
  pr_panel_winid = -1
enddef

def DoMergePR()
  var url = pr_url_store
  if url == ''
    return
  endif
  redraw | echo 'git-changes: merging PR...'
  var out = trim(system('gh pr merge ' .. shellescape(url) .. ' --merge 2>&1'))
  if v:shell_error != 0
    echohl ErrorMsg | echo 'git-changes: merge failed — ' .. out | echohl None
    return
  endif
  echo 'git-changes: merged! ' .. url
  ClosePRPanel()
enddef

def CopilotPRFix()
  var url = pr_url_store
  if url == ''
    return
  endif

  redraw | echo 'git-changes: asking Copilot about conflicts...'

  var token = trim(system('gh auth token 2>&1'))
  if v:shell_error != 0
    echohl ErrorMsg | echo 'git-changes (copilot): ' .. token | echohl None
    return
  endif

  # extract PR number from URL for context
  var pr_num = matchstr(url, '/pull/\zs\d\+')
  var prompt =
    'I have merge conflicts in GitHub PR ' .. pr_num .. ' (' .. url .. '). '
    .. 'Give me step-by-step instructions to resolve them locally using git. '
    .. 'Be concise and use git commands.'

  var payload = json_encode({
    model: 'gpt-4o',
    messages: [{role: 'user', content: prompt}],
    max_tokens: 400,
    temperature: 0.2,
  })

  var tmp = tempname()
  writefile([payload], tmp)
  var resp = system(
    'curl -s -X POST https://api.githubcopilot.com/chat/completions'
    .. ' -H ' .. shellescape('Authorization: Bearer ' .. token)
    .. ' -H "Content-Type: application/json"'
    .. ' -H "Copilot-Integration-Id: copilot-cli"'
    .. ' -H "editor-version: gh-copilot/1.0.0"'
    .. ' -d @' .. shellescape(tmp)
  )
  delete(tmp)

  if trim(resp) == ''
    echohl ErrorMsg | echo 'git-changes (copilot): no response' | echohl None
    return
  endif

  try
    var parsed = json_decode(resp)
    if type(parsed) == v:t_dict && has_key(parsed, 'message')
      echohl ErrorMsg | echo 'git-changes (copilot): ' .. parsed.message | echohl None
      return
    endif
    var suggestion = trim(parsed.choices[0].message.content)
    if suggestion == ''
      echohl WarningMsg | echo 'git-changes (copilot): empty response' | echohl None
      return
    endif
    ClosePRPanel()
    OpenCopilotAdviceBuffer(suggestion, url)
  catch
    echohl ErrorMsg | echo 'git-changes (copilot): ' .. resp[: 200] | echohl None
  endtry
enddef

def OpenCopilotAdviceBuffer(advice: string, url: string)
  noautocmd botright new
  execute 'resize 20'

  setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
  setlocal nonumber norelativenumber signcolumn=no
  setlocal wrap
  setlocal filetype=markdown
  setlocal statusline=\ COPILOT\ CONFLICT\ ADVICE\ \ \ q\ close

  nnoremap <buffer><nowait> q  <ScriptCmd>close<CR>

  var lines: list<string> = ['  CONFLICT RESOLUTION ADVICE', '', '  PR: ' .. url, '']
  for ln in split(advice, "\n")
    lines->add('  ' .. ln)
  endfor
  lines->add('')
  lines->add('  q  close')

  setline(1, lines)
  deletebufline(bufnr(), len(lines) + 1, line('$'))
  setlocal nomodifiable
  normal! gg
enddef
