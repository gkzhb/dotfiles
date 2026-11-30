-- Git集成
local M = {
  'tpope/vim-fugitive',
  cmd = {
    'G',
    'Git',
    'Gdiffsplit',
    'Gread',
    'Gwrite',
    'Ggrep',
    'GMove',
    'GDelete',
    'GBrowse',
    'GRemove',
    'GRename',
    'Glgrep',
    'Gedit',
    'Gclog',
  },
  ft = { 'fugitive' },
}

-- Pipe precommit log into a new buffer
-- > from https://github.com/tpope/vim-fugitive/issues/1854
function FugitiveAfterGit()
  if not vim.fn.exists('*FugitiveResult') then
    return
  end
  local result = vim.fn.FugitiveResult()
  if
    not vim.fn.filereadable(result.file or '')
    or (result.args and result.args[0] or '') ~= 'commit'
    or not result.exit_status
  then
    return
  end
  vim.cmd([[Gsplit -]])
end

-- Use status metadata rather than splitting displayed rename paths on " -> ".
local function openCodeDiff()
  local stat = vim.b.fugitive_status or {}
  local root = stat.work_tree or vim.fn.FugitiveWorkTree()
  local section, filename
  local lines = vim.api.nvim_buf_get_lines(0, 0, vim.fn.line('.'), false)
  for i = #lines, 1, -1 do
    filename = filename or lines[i]:match('^[A-Z?] (.*)$')
    section = lines[i]:match('^(%a+) %(%d+%+?%)$')
    if section then
      break
    end
  end

  local record = ((stat.files or {})[section] or {})[filename] or {}
  local paths = record.relative or (filename and { filename } or {})
  local path = paths[1]
  if section ~= 'Staged' and section ~= 'Unstaged' and section ~= 'Untracked' then
    path = nil
  end

  require('lazy').load({ plugins = { 'codediff.nvim' } })
  local git = require('codediff.core.git')
  local view = require('codediff.ui.view')
  git.get_status(root, function(err, status)
    vim.schedule(function()
      if err then
        vim.notify(err, vim.log.levels.ERROR)
        return
      end
      if not path then
        view.create({
          mode = 'explorer',
          git_root = root,
          original_path = '',
          modified_path = '',
          explorer_data = { status_result = status },
        })
        return
      end

      local session = {
        mode = 'standalone',
        git_root = root,
        original_path = paths[2] or path,
        modified_path = root .. '/' .. path,
        original_revision = ':0',
      }
      for _, conflict in ipairs(status.conflicts or {}) do
        if conflict.path == path then
          session.original_path = path
          session.modified_path = path
          session.original_revision = ':3'
          session.modified_revision = ':2'
          session.conflict = true
          view.create(session, vim.filetype.match({ filename = path }) or '')
          return
        end
      end

      if section == 'Staged' then
        session.modified_path = path
        session.modified_revision = ':0'
        git.resolve_revision('HEAD', root, function(_, revision)
          vim.schedule(function()
            -- An unborn HEAD is rendered as an empty original by CodeDiff.
            session.original_revision = revision or 'HEAD'
            view.create(session, vim.filetype.match({ filename = path }) or '')
          end)
        end)
      else
        view.create(session, vim.filetype.match({ filename = path }) or '')
      end
    end)
  end)
end

function M.config()
  vim.cmd([[
    augroup FugitiveRelated
      autocmd!
      autocmd User FugitiveChanged call v:lua.FugitiveAfterGit()
    augroup END
  ]])

  -- FugitiveIndex runs after both the initial render and every status refresh.
  vim.api.nvim_create_autocmd('User', {
    group = 'FugitiveRelated',
    pattern = 'FugitiveIndex',
    callback = function(args)
      for _, key in ipairs({ 'dd', 'dv', 'dh', 'ds', 'dp' }) do
        vim.keymap.set('n', key, openCodeDiff, {
          buffer = args.buf,
          silent = true,
          desc = 'Show diff with CodeDiff',
        })
      end
    end,
  })
end

M.keys = {
  { '<leader>g', group = 'git related' },
  { '<leader>gs', '<cmd>G<CR>', desc = 'git status' },
  { '<leader>gb', '<cmd>G blame<CR>', desc = 'git blame' },
  { '<leader>g<Space>', ':G<Space>', desc = 'git command', silent = false },
}

return M
