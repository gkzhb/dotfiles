-- Run with: nvim --headless -u NONE -i NONE -l tests/test_codediff.lua
-- Uses installed plugins, temporary Git repositories, and isolated Lazy state.
local configRoot = vim.fn.fnamemodify(debug.getinfo(1).source:sub(2), ':p:h:h')
local pluginRoot = vim.env.NVIM_TEST_PLUGIN_ROOT or (vim.fn.stdpath('data') .. '/lazy')
local temp = vim.fn.tempname()
vim.fn.mkdir(temp, 'p')
temp = vim.uv.fs_realpath(temp)
for _, kind in ipairs({ 'CONFIG', 'DATA', 'STATE', 'CACHE' }) do
  vim.env['XDG_' .. kind .. '_HOME'] = temp .. '/xdg-' .. kind:lower()
end
vim.opt.rtp:prepend(configRoot)
vim.opt.rtp:prepend(pluginRoot .. '/lazy.nvim')
vim.g.mapleader = ' '
vim.o.swapfile = false
vim.o.columns = 160
vim.o.lines = 50

local function write(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
  vim.fn.writefile(lines, path)
end

local function git(root, ...)
  local args = { 'git', '-C', root, ... }
  local result = vim.system(args, { text = true }):wait()
  assert(result.code == 0, vim.inspect(args) .. '\n' .. result.stderr)
  return vim.trim(result.stdout)
end

local function initRepo(name)
  local root = temp .. '/' .. name
  vim.fn.mkdir(root, 'p')
  git(root, 'init', '-q', '-b', 'main')
  git(root, 'config', 'user.name', 'CodeDiff test')
  git(root, 'config', 'user.email', 'codediff@example.invalid')
  git(root, 'config', 'commit.gpgsign', 'false')
  git(root, 'config', 'core.hooksPath', '/dev/null')
  return root
end

local function waitFor(check, message)
  assert(vim.wait(10000, check, 10), message)
end

local count = 0
local function run()
  -- -u NONE disables loadplugins; Lazy deliberately skips setup in that case.
  vim.go.loadplugins = true
  require('lazy').setup({
    spec = {
      require('plugins.editors.fugitive'),
      require('plugins.tools.vsc-diff'),
    },
    root = pluginRoot,
    lockfile = temp .. '/lazy-lock.json',
    install = { missing = false },
    checker = { enabled = false },
    change_detection = { enabled = false },
    rocks = { enabled = false },
    pkg = { enabled = false },
    readme = { enabled = false },
    performance = { rtp = { reset = false } },
  })
  local lazyConfig = require('lazy.core.config')
  assert(lazyConfig.plugins['codediff.nvim'])
  assert(not lazyConfig.plugins['codediff.nvim']._.loaded, 'CodeDiff must remain lazy until invoked')
  assert(vim.fn.maparg('<leader>gl', 'n') ~= '', 'Missing global CodeDiff explorer shortcut')
  local tool = table.concat(vim.fn.readfile(configRoot .. '/lua/plugins/tool.lua'), '\n')
  assert(tool:find("require('plugins.tools.vsc-diff')", 1, true), 'Missing tool loader import')
  assert(vim.fn.maparg('dd', 'n') == '', 'No global dd override')

  local root = initRepo('repo')
  write(root .. '/mixed.txt', { 'base' })
  write(root .. '/old -> name.txt', { 'renamed content' })
  write(root .. '/deleted.txt', { 'deleted content' })
  write(root .. '/removed.txt', { 'removed content' })
  git(root, 'add', '.')
  git(root, 'commit', '-qm', 'base')
  write(root .. '/mixed.txt', { 'staged' })
  git(root, 'add', 'mixed.txt')
  write(root .. '/mixed.txt', { 'working' })
  git(root, 'mv', 'old -> name.txt', 'new name.txt')
  git(root, 'rm', '-q', 'deleted.txt')
  vim.fn.delete(root .. '/removed.txt')
  write(root .. '/added.txt', { 'added' })
  git(root, 'add', 'added.txt')
  write(root .. '/untracked name.txt', { 'untracked' })

  -- Opening a project file from outside its repository must still find its tree.
  vim.cmd.cd(temp)
  vim.cmd.edit(root .. '/mixed.txt')
  local lifecycle = require('codediff.ui.lifecycle')
  vim.api.nvim_feedkeys(vim.g.mapleader .. 'gl', 'xt', false)
  waitFor(function()
    return lifecycle.get_explorer(vim.api.nvim_get_current_tabpage()) ~= nil
  end, 'Global shortcut must open CodeDiff explorer from the current file repository')
  assert(lifecycle.get_session(vim.api.nvim_get_current_tabpage()).git_root == root)
  assert(vim.fn.getcwd() == temp, 'Opening explorer must not change cwd')
  local explorer = lifecycle.get_explorer(vim.api.nvim_get_current_tabpage())
  local function explorerVisible()
    return explorer.split.winid and vim.api.nvim_win_is_valid(explorer.split.winid)
  end
  assert(explorerVisible(), 'Explorer must initially be visible')
  waitFor(function()
    local mapping = vim.fn.maparg('<leader>gl', 'n', false, true)
    return mapping.buffer == 1 and mapping.callback ~= nil
  end, 'Missing local explorer toggle')
  local toggle = vim.fn.maparg('<leader>gl', 'n', false, true)
  toggle.callback()
  waitFor(function()
    return not explorerVisible()
  end, 'Shortcut must hide explorer')
  toggle.callback()
  waitFor(explorerVisible, 'Shortcut must show explorer')
  vim.cmd.tabclose()
  assert(vim.fn.maparg('<leader>gl', 'n') ~= '', 'Global shortcut must survive closing CodeDiff')
  count = count + 1

  -- Keep cwd outside the repository to verify routing uses Fugitive's work tree.
  vim.cmd.cd(temp)
  vim.cmd.edit(root .. '/mixed.txt')
  vim.cmd.Git()
  local statusBuf = vim.api.nvim_get_current_buf()
  local statusTab = vim.api.nvim_get_current_tabpage()

  -- Fugitive's single-file diff has no explorer: gl must open one, not close it.
  for i, line in ipairs(vim.api.nvim_buf_get_lines(statusBuf, 0, -1, false)) do
    if line:sub(3) == 'mixed.txt' then
      vim.api.nvim_win_set_cursor(0, { i, 0 })
      break
    end
  end
  vim.fn.maparg('dd', 'n', false, true).callback()
  waitFor(function()
    local session = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
    return session and session.mode == 'standalone' and session.stored_diff_result ~= nil
  end, 'Single-file diff must render before opening its tree')
  local standaloneTab = vim.api.nvim_get_current_tabpage()
  local beforeIndex = git(root, 'write-tree')
  for _, win in ipairs({ lifecycle.get_windows(standaloneTab) }) do
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_feedkeys(vim.g.mapleader .. 'gl', 'xt', false)
    waitFor(function()
      local tab = vim.api.nvim_get_current_tabpage()
      return tab ~= standaloneTab and lifecycle.get_explorer(tab) ~= nil
    end, 'Shortcut from single-file diff must open Git changes tree, not close the diff')
    assert(lifecycle.get_session(standaloneTab), 'Opening tree must preserve the single-file diff')
    assert(lifecycle.get_session(vim.api.nvim_get_current_tabpage()).git_root == root)
    assert(vim.fn.getcwd() == temp, 'Opening tree must not change cwd')
    vim.cmd.tabclose()
    vim.api.nvim_set_current_tabpage(standaloneTab)
    count = count + 1
  end
  vim.cmd.tabclose()
  vim.api.nvim_set_current_tabpage(statusTab)
  assert(git(root, 'write-tree') == beforeIndex, 'Opening tree must not alter the index')

  vim.api.nvim_feedkeys(vim.g.mapleader .. 'gl', 'xt', false)
  waitFor(function()
    local tab = vim.api.nvim_get_current_tabpage()
    return tab ~= statusTab and lifecycle.get_explorer(tab) ~= nil
  end, 'Shortcut from Fugitive status must open CodeDiff Git changes tree')
  assert(lifecycle.get_session(vim.api.nvim_get_current_tabpage()).git_root == root)
  vim.cmd.tabclose()
  count = count + 1

  local function select(section, filename)
    vim.api.nvim_set_current_tabpage(statusTab)
    local currentSection
    for i, line in ipairs(vim.api.nvim_buf_get_lines(statusBuf, 0, -1, false)) do
      currentSection = line:match('^(%a+) %(%d+%+?%)$') or currentSection
      if currentSection == section and (not filename or line:sub(3) == filename) then
        vim.api.nvim_win_set_cursor(0, { i, 0 })
        return
      end
    end
    error('Missing status entry: ' .. section .. '/' .. tostring(filename))
  end

  local function compare(section, filename, original, modified, key)
    select(section, filename)
    local beforeIndex = git(root, 'write-tree')
    local mapping = vim.fn.maparg(key or 'dd', 'n', false, true)
    assert(mapping.buffer == 1 and mapping.callback, 'Missing CodeDiff buffer mapping')
    mapping.callback()
    waitFor(function()
      local tab = vim.api.nvim_get_current_tabpage()
      local session = lifecycle.get_session(tab)
      return tab ~= statusTab and session and session.stored_diff_result ~= nil
    end, 'CodeDiff did not finish rendering')
    local session = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
    assert(session.git_root == root, 'Wrong repository root')
    assert(session.layout == 'side-by-side')
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(session.original_bufnr, 0, -1, false), original))
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(session.modified_bufnr, 0, -1, false), modified))
    vim.cmd.tabclose()
    assert(git(root, 'write-tree') == beforeIndex, 'Viewing diff modified the index')
    count = count + 1
  end

  compare('Staged', 'mixed.txt', { 'base' }, { 'staged' })
  compare('Unstaged', 'mixed.txt', { 'staged' }, { 'working' }, 'dv')
  compare('Staged', 'old -> name.txt -> new name.txt', { 'renamed content' }, { 'renamed content' }, 'dh')
  compare('Staged', 'added.txt', { '' }, { 'added' }, 'ds')
  compare('Staged', 'deleted.txt', { 'deleted content' }, { '' })
  compare('Unstaged', 'removed.txt', { 'removed content' }, { '' })
  compare('Untracked', 'untracked name.txt', { '' }, { 'untracked' }, 'dp')

  -- Expanded inline hunks still route to the parent file and section.
  select('Unstaged', 'mixed.txt')
  vim.cmd('normal =')
  vim.cmd('normal! j')
  vim.fn.maparg('dd', 'n', false, true).callback()
  waitFor(function()
    local session = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
    return session and session.stored_diff_result ~= nil
  end, 'Expanded hunk diff missing')
  local hunkSession = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
  assert(hunkSession.original_revision == ':0')
  assert(hunkSession.modified_path == root .. '/mixed.txt')
  vim.cmd.tabclose()
  count = count + 1

  -- Refresh restores our mappings without altering stage/unstage/inline keys.
  local native = {}
  for _, key in ipairs({ 's', 'u', '-', '=' }) do
    native[key] = vim.fn.maparg(key, 'n')
    assert(native[key] ~= '')
  end
  vim.cmd.edit()
  for _, key in ipairs({ 'dd', 'dv', 'dh', 'ds', 'dp' }) do
    assert(vim.fn.maparg(key, 'n', false, true).callback)
  end
  for key, rhs in pairs(native) do
    assert(vim.fn.maparg(key, 'n') == rhs)
  end
  count = count + 1

  select('Staged')
  vim.fn.maparg('dd', 'n', false, true).callback()
  waitFor(function()
    return lifecycle.get_explorer(vim.api.nvim_get_current_tabpage()) ~= nil
  end, 'Header must open CodeDiff explorer')
  assert(require('codediff.config').options.explorer.view_mode == 'tree')
  assert(require('codediff.config').options.explorer.position == 'left')
  assert(require('codediff.config').options.explorer.auto_refresh)
  assert(require('codediff.config').options.diff.compute_moves)
  assert(require('codediff.config').options.diff.max_computation_time_ms == 5000)
  assert(not require('codediff.config').options.diff.ignore_trim_whitespace)
  vim.cmd.tabclose()
  count = count + 1

  -- Freshly staged content must not use stale :0 buffers.
  write(root .. '/mixed.txt', { 'restaged' })
  git(root, 'add', 'mixed.txt')
  vim.cmd.edit()
  compare('Staged', 'mixed.txt', { 'base' }, { 'restaged' })

  -- Unborn HEAD renders an empty original, without making an initial commit.
  local unborn = initRepo('unborn')
  write(unborn .. '/first.txt', { 'first' })
  git(unborn, 'add', 'first.txt')
  vim.cmd.edit(unborn .. '/first.txt')
  vim.cmd.Git()
  statusBuf = vim.api.nvim_get_current_buf()
  statusTab = vim.api.nvim_get_current_tabpage()
  root = unborn
  compare('Staged', 'first.txt', { '' }, { 'first' })

  -- Conflicts route to CodeDiff's three-way view without writing/staging files.
  root = initRepo('conflict')
  write(root .. '/conflict.txt', { 'base' })
  git(root, 'add', '.')
  git(root, 'commit', '-qm', 'base')
  git(root, 'checkout', '-qb', 'incoming')
  write(root .. '/conflict.txt', { 'theirs' })
  git(root, 'commit', '-qam', 'incoming')
  git(root, 'checkout', '-q', 'main')
  write(root .. '/conflict.txt', { 'ours' })
  git(root, 'commit', '-qam', 'current')
  local merge = vim.system({ 'git', '-C', root, 'merge', '--no-edit', 'incoming' }, { text = true }):wait()
  assert(merge.code == 1, 'Expected a merge conflict')
  local diskContent = vim.fn.readfile(root .. '/conflict.txt')
  local indexContent = git(root, 'ls-files', '--stage')
  vim.cmd.edit(root .. '/conflict.txt')
  vim.cmd.Git()
  statusBuf = vim.api.nvim_get_current_buf()
  statusTab = vim.api.nvim_get_current_tabpage()
  select('Unstaged', 'conflict.txt')
  vim.fn.maparg('dd', 'n', false, true).callback()
  waitFor(function()
    local session = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
    return session and session.result_bufnr ~= nil
  end, 'Conflict result pane missing')
  local conflict = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
  assert(conflict.original_revision == ':3' and conflict.modified_revision == ':2')
  assert(vim.deep_equal(vim.api.nvim_buf_get_lines(conflict.original_bufnr, 0, -1, false), { 'theirs' }))
  assert(vim.deep_equal(vim.api.nvim_buf_get_lines(conflict.modified_bufnr, 0, -1, false), { 'ours' }))
  assert(vim.deep_equal(vim.fn.readfile(root .. '/conflict.txt'), diskContent))
  assert(git(root, 'ls-files', '--stage') == indexContent)
  lifecycle.cleanup_all()
  vim.cmd('tabclose!')
  count = count + 1

  print(('CodeDiff: %d integration checks passed'):format(count))
end

local ok, err = xpcall(run, debug.traceback)
pcall(function()
  require('codediff.ui.lifecycle').cleanup_all()
end)
vim.fn.delete(temp, 'rf')
if not ok then
  io.stderr:write(err .. '\n')
  vim.cmd('cquit 1')
end
vim.cmd('qa!')
