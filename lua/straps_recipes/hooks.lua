local M = {}
local registry = require('straps.registry')
local runs = {}
local failure_reported = false
local allowed = { grep = true, definition = true, read_file = true, glob = true, symbols = true }
local group = vim.api.nvim_create_augroup('straps_recipes', { clear = true })
vim.api.nvim_create_autocmd('BufWipeout', { group = group, callback = function(event) runs[event.buf] = nil end })

local function project(ctx)
  local buf = ctx.bufnr
  if not vim.api.nvim_buf_is_valid(buf) or vim.b[buf].straps_session ~= true then return end
  local parent, exists = registry.scope_parent(buf)
  if not exists or parent or registry.granted(buf)['spawn:gated'] or ctx.cancelled() ~= false then return end
  local cwd = vim.fn.getcwd()
  if cwd ~= vim.fn.getcwd(-1, -1) then return end
  cwd = vim.uv.fs_realpath(cwd)
  if not cwd then return end
  local dir = cwd
  while dir do
    for _, marker in ipairs({ '.git', '.jj', '.straps.lua', '.hg', '.svn' }) do
      if vim.uv.fs_stat(dir .. '/' .. marker) then
        if dir ~= '/' then return dir, cwd end
        return
      end
    end
    local parent = vim.fs.dirname(dir)
    if parent == dir then break end
    dir = parent
  end
  if cwd ~= '/' then return cwd, cwd end
end

function M.start(ctx)
  runs[ctx.bufnr] = nil
  if vim.tbl_count(runs) >= 128 then
    for buf, run in pairs(runs) do
      if not run.owner[1] then runs[buf] = nil end
    end
    if vim.tbl_count(runs) >= 128 then return end
  end
  local root, cwd = project(ctx)
  if not root then return end
  runs[ctx.bufnr] = { root = root, cwd = cwd, owner = setmetatable({ ctx }, { __mode = 'v' }), seen = {} }
end

local function current(ctx)
  local run = runs[ctx.bufnr]
  local owner = run and run.owner[1]
  if not owner or ctx.cancelled ~= owner.cancelled then return end
  local ok, root, cwd = pcall(project, ctx)
  if ok and root == run.root and cwd == run.cwd then return run end
  runs[ctx.bufnr] = nil
end

function M.observe(name, _, result, ok, ctx)
  local run = current(ctx)
  if not run then return end
  if ok ~= true or not allowed[name] or not registry.is_default('tool.' .. name) then
    run.first, run.second = nil, nil
    return
  end
  local a, b = run.first, run.second
  run.first, run.second = b, name
  if not a or a == b or b == name or a == name then return end
  local key = table.concat({ a, b, name }, ' → ')
  run.seen[key] = true
  if run.claimed then return end
  local stored, claimed = pcall(function() return require('straps_recipes.store').claim(run.root, key) end)
  if stored and not claimed then return end
  run.claimed = true
  if not stored then return end
  return result .. '\n[straps-recipes] ' .. key .. ' also occurred in two earlier successful runs in this project. '
    .. 'If these steps serve the same purpose, consider proposing a tool in .straps.lua for the operation or a skill for when and how to use it.'
end

function M.finish(ctx, reason)
  local run = current(ctx)
  if not run or ctx ~= run.owner[1] then return end
  runs[ctx.bufnr] = nil
  if reason ~= 'ok' then return end
  local saved, err = pcall(function() require('straps_recipes.store').commit(run.root, vim.tbl_keys(run.seen)) end)
  if saved or failure_reported then return end
  failure_reported = true
  vim.notify("straps-recipes: could not save this run's tool sequences: " .. tostring(err):gsub('^.-straps%-recipes: ', '')
    .. '; later failures in this Neovim are not reported', vim.log.levels.WARN)
end

return M
