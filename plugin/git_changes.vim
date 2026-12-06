vim9script

if exists('g:loaded_git_changes')
  finish
endif
g:loaded_git_changes = 1

if !has('vim9script')
  echoerr 'git-changes requires Vim9 (Vim 9.0+)'
  finish
endif

# Colours match vim-explorer's sidebar (VSCode Dark Modern). Override any
# GitChanges* group in your vimrc or colorscheme.
def Highlights()
  hi default GitChangesNormal      ctermbg=234 guibg=#181818
  hi default GitChangesInput       ctermfg=252 ctermbg=237 guifg=#cccccc guibg=#313131
  hi default GitChangesPlaceholder ctermfg=244 guifg=#808080 cterm=italic gui=italic
  hi default GitChangesTitle       ctermfg=250 guifg=#bbbbbb cterm=bold gui=bold
  hi default GitChangesToolbar     ctermfg=250 guifg=#bbbbbb
  hi default GitChangesButton      ctermfg=231 ctermbg=32 guifg=#ffffff guibg=#0078d4 cterm=bold gui=bold
  hi default GitChangesSection     ctermfg=250 guifg=#bbbbbb cterm=bold gui=bold
  hi default GitChangesChevron     ctermfg=245 guifg=#8a8a8a
  hi default GitChangesCount       ctermfg=252 ctermbg=238 guifg=#cccccc guibg=#444444
  hi default GitChangesAction      ctermfg=245 guifg=#8a8a8a
  hi default GitChangesDim         ctermfg=243 guifg=#7a7a7a
  hi default GitChangesModified    ctermfg=179 guifg=#e2c08d
  hi default GitChangesAdded       ctermfg=114 guifg=#73c991
  hi default GitChangesDeleted     ctermfg=167 guifg=#c74e39
  hi default GitChangesDeletedName ctermfg=167 guifg=#c74e39 cterm=strikethrough gui=strikethrough
  hi default GitChangesRenamed     ctermfg=110 guifg=#73c2fb
  hi default GitChangesConflict    ctermfg=168 guifg=#e4676b
  hi default GitChangesCursor      ctermbg=236 guibg=#2a2d2e
  hi default GitChangesStatus      ctermfg=246 ctermbg=234 guifg=#9d9d9d guibg=#181818
  hi default link GitChangesPopup       Pmenu
  hi default link GitChangesPopupBorder Comment
enddef
Highlights()
augroup GitChangesColors
  autocmd!
  autocmd ColorScheme * Highlights()
augroup END

command! GitChanges git_changes#Toggle()
command! GitPullRequest git_changes#PullRequest()
command! GitPullRequestRefresh git_changes#Refresh()

if !hasmapto('<Plug>(GitChangesToggle)')
  nnoremap <silent> <leader>gs <ScriptCmd>git_changes#Toggle()<CR>
endif
