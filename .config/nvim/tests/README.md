# CodeDiff / Fugitive integration

`<leader>gl` (Space → g → l) or `:CodeDiff` opens the repository explorer with a
left-hand tree and side-by-side diffs. In an explorer view, `<leader>gl` toggles the
sidebar. In a single-file diff, it opens the repository's changes tree in another
tab without closing the current diff. From Fugitive status it uses the work tree,
even when Neovim's working directory is outside the repository. The shortcut uses
CodeDiff's internal lifecycle/Git/view APIs for these special buffers; `:CodeDiff`
itself still has the plugin's original behavior (closing an existing diff tab).
In Fugitive status (`<leader>gs`), `dd`, `dv`, `dh`, `ds`, and `dp` open the file
under the cursor with CodeDiff. Staged entries compare HEAD to the index; unstaged
entries compare the index to the working tree. Section headings open the explorer.
`=` still expands Fugitive's inline diff, and `s`, `u`, and `-` keep their original
stage/unstage behavior. Close the CodeDiff tab to return to status.

The configuration is managed by Lazy; restart Neovim after editing it. If the plugin
is not installed yet, use `:Lazy install`. CodeDiff downloads its native diff library
on first use if necessary.

Run the isolated integration checks from the Neovim configuration directory:

```sh
nvim --headless -u NONE -i NONE -l tests/test_codediff.lua
```

## CoC URI compatibility

The CoC configuration explicitly loads `compat/autoload/coc/util.vim`. It skips
CodeDiff virtual buffers at CoC's document-creation boundary; real working files
remain enabled. `b:coc_enabled = 0` alone is insufficient in the installed CoC
version because `Document.init` parses the URI before checking attachment.
The adapter preserves the original function with a direct `funcref`, is safe to
source twice, and does not rename CodeDiff buffers or modify installed plugins.

Run the real-CoC regression (extensions disabled, temporary XDG/data directories):

```sh
nvim --headless -u NONE -i NONE -l tests/test_codediff_coc.lua
```

Tests use installed `lazy.nvim`, `vim-fugitive`, and `codediff.nvim`, temporary Git
repositories, and temporary XDG/Lazy state; they do not run the user's full init,
update plugins, or alter the user's repositories. Set `NVIM_TEST_PLUGIN_ROOT` if
plugins are installed outside the usual `stdpath('data')/lazy` directory.
