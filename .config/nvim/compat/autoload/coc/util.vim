" CoC parses the URI even when b:coc_enabled=0 or buftype=nowrite.
" CodeDiff's virtual names are not valid for CoC's URI parser. Skip document
" creation for this scheme without renaming buffers or disabling real files.
" Load explicitly from the CoC config, after its runtime path is available.
if exists('s:originalGetBufOptions')
  finish
endif

if !exists('*coc#util#get_bufoptions')
  runtime autoload/coc/util.vim
endif
let s:originalGetBufOptions = funcref('coc#util#get_bufoptions')

function! coc#util#get_bufoptions(bufnr, max) abort
  if bufname(a:bufnr) =~# '^codediff://'
    call setbufvar(a:bufnr, 'coc_enabled', 0)
    return v:null
  endif
  return call(s:originalGetBufOptions, [a:bufnr, a:max])
endfunction
