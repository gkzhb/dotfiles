-- :CodeDiff toggles an existing diff tab closed; gl must open its Git tree instead.
local function openCodeDiffExplorer()
  local lifecycle = require('codediff.ui.lifecycle')
  local tab = vim.api.nvim_get_current_tabpage()
  local explorer = lifecycle.get_explorer(tab)
  if explorer then
    require('codediff.ui.explorer').toggle_visibility(explorer)
    return
  end

  local session = lifecycle.get_session(tab)
  local root = session and session.git_root
  if not root and vim.bo.filetype == 'fugitive' then
    root = (vim.b.fugitive_status or {}).work_tree or vim.fn.FugitiveWorkTree()
  end
  if not root or root == '' then
    if session then
      vim.notify('Current diff has no Git repository', vim.log.levels.WARN)
    else
      vim.cmd('CodeDiff')
    end
    return
  end

  require('codediff.core.git').get_status(root, function(err, status)
    vim.schedule(function()
      if err then
        vim.notify(err, vim.log.levels.ERROR)
        return
      end
      if not vim.api.nvim_tabpage_is_valid(tab) or vim.api.nvim_get_current_tabpage() ~= tab then
        return
      end
      if #status.staged == 0 and #status.unstaged == 0 and #(status.conflicts or {}) == 0 then
        vim.notify('No changes to show', vim.log.levels.INFO)
        return
      end
      require('codediff.ui.view').create({
        mode = 'explorer',
        git_root = root,
        original_path = '',
        modified_path = '',
        explorer_data = { status_result = status },
      })
    end)
  end)
end

local M = {
  'esmuellert/codediff.nvim',
  cmd = 'CodeDiff',
  keys = {
    { '<leader>gl', openCodeDiffExplorer, desc = 'Open CodeDiff explorer', mode = 'n' },
  },
  opts = {
    keymaps = {
      view = {
        toggle_explorer = '<leader>gl',
      },
    },
    diff = {
      layout = 'side-by-side',
      compute_moves = true,
      max_computation_time_ms = 5000,
      ignore_trim_whitespace = false,
    },
    explorer = {
      position = 'left',
      auto_refresh = true,
      view_mode = 'tree',
    },
  },
}
return M
