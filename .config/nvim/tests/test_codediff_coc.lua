-- Run: nvim --headless -u NONE -i NONE -l tests/test_codediff_coc.lua
-- Starts real CoC without extensions, using temporary repositories/XDG state.
local configRoot = vim.fn.fnamemodify(debug.getinfo(1).source:sub(2), ':p:h:h')
local pluginRoot = vim.env.NVIM_TEST_PLUGIN_ROOT or (vim.fn.stdpath('data') .. '/lazy')
local temp = vim.fn.tempname()
vim.fn.mkdir(temp, 'p')
temp = vim.uv.fs_realpath(temp)
for _, kind in ipairs({ 'CONFIG', 'DATA', 'STATE', 'CACHE' }) do
  vim.env['XDG_' .. kind .. '_HOME'] = temp .. '/xdg-' .. kind:lower()
end
vim.env.COC_NO_PLUGINS = '1'
vim.g.coc_global_extensions = {}
vim.g.coc_data_home = temp .. '/coc-data'
vim.g.coc_config_home = temp .. '/coc-config'
vim.opt.rtp:prepend(configRoot)
vim.opt.rtp:prepend(pluginRoot .. '/lazy.nvim')
vim.o.swapfile = false
vim.o.columns = 160
vim.o.lines = 50

local function waitFor(check, message)
  assert(vim.wait(10000, check, 10), message)
end

local function run()
  local root = temp .. '/repo'
  vim.fn.mkdir(root, 'p')
  local function git(...)
    local result = vim.system({ 'git', '-C', root, ... }, { text = true }):wait()
    assert(result.code == 0, result.stderr)
  end
  git('init', '-q')
  git('config', 'user.name', 'CodeDiff test')
  git('config', 'user.email', 'codediff@example.invalid')
  git('config', 'commit.gpgsign', 'false')
  git('config', 'core.hooksPath', '/dev/null')
  vim.fn.writefile({ 'base' }, root .. '/sample.txt')
  git('add', '.')
  git('commit', '-qm', 'base')
  vim.fn.writefile({ 'working' }, root .. '/sample.txt')
  vim.cmd.edit(root .. '/sample.txt')
  local workingBuf = vim.api.nvim_get_current_buf()

  vim.go.loadplugins = true
  require('lazy').setup({
    spec = {
      {
        'neoclide/coc.nvim',
        lazy = false,
        config = function()
          vim.cmd('runtime compat/autoload/coc/util.vim')
        end,
      },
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
  waitFor(function()
    return vim.g.coc_service_initialized == 1
  end, 'Real CoC server did not initialize')
  assert(vim.fn['coc#util#get_bufoptions'](workingBuf, 1000000).lines ~= vim.NIL)

  local lifecycle = require('codediff.ui.lifecycle')
  vim.cmd('CodeDiff file HEAD')
  waitFor(function()
    local session = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
    return session and session.stored_diff_result ~= nil
  end, 'CodeDiff did not finish rendering')
  -- A synchronous RPC round trip drains the earlier BufCreate/BufEnter events.
  vim.fn.CocAction('hasProvider', 'hover', workingBuf)
  local messages = table.concat(vim.fn['coc#client#get_client']('coc').stderr or {}, '\n')
    .. vim.api.nvim_exec2('messages', { output = true }).output
  assert(not messages:find('[UriError]', 1, true), messages)
  assert(not messages:find('UnhandledRejection', 1, true), messages)
  local session = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
  assert(vim.api.nvim_buf_get_name(session.original_bufnr):find('codediff:///', 1, true) == 1)
  assert(vim.b[session.original_bufnr].coc_enabled == 0, 'CodeDiff virtual buffer must be excluded from CoC')
  assert(vim.fn['coc#util#get_bufoptions'](session.original_bufnr, 1000000) == vim.NIL)
  assert(vim.b[workingBuf].coc_enabled ~= 0, 'Real working file must retain CoC')
  assert(vim.fn['coc#util#get_bufoptions'](workingBuf, 1000000).lines ~= vim.NIL)
  -- Sourcing the compatibility layer again must not wrap itself recursively.
  vim.cmd('runtime compat/autoload/coc/util.vim')
  assert(vim.fn['coc#util#get_bufoptions'](workingBuf, 1000000).lines ~= vim.NIL)
  local config = table.concat(vim.fn.readfile(configRoot .. '/lua/plugins/lsps/coc-nvim.lua'), '\n')
  assert(config:find("vim.cmd('runtime compat/autoload/coc/util.vim')", 1, true))
  print('CodeDiff + real CoC: URI error absent; virtual buffers excluded; working file enabled')
end

local ok, err = xpcall(run, debug.traceback)
pcall(function()
  require('codediff.ui.lifecycle').cleanup_all()
end)
pcall(vim.fn['coc#rpc#stop'])
vim.fn.delete(temp, 'rf')
if not ok then
  io.stderr:write(err .. '\n')
  vim.cmd('cquit 1')
end
vim.cmd('qa!')
