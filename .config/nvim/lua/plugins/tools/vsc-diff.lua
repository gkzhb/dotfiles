local M = {
  'esmuellert/codediff.nvim',
  cmd = 'CodeDiff',
  opts = {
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
