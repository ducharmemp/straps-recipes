local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))
vim.opt.rtp:prepend(vim.env.STRAPS_ROOT)
vim.opt.rtp:prepend(root)
local helpers = dofile(root .. "/tests/helpers.lua")
require("straps.tools").register()
require("straps.editor").register()
require("straps_recipes").setup()
local store = require("straps_recipes.store")
local claim = store.claim
store.claim = function(...)
  local ok, value = pcall(claim, ...)
  if not ok then io.stderr:write(tostring(value) .. "\n"); error(value, 0) end
  return value
end
local buffer = helpers.session()
vim.cmd.cd(vim.fn.fnameescape(assert(vim.env.RECIPES_WORKER_PROJECT)))
local barrier = vim.env.RECIPES_WORKER_BARRIER
if barrier then store.lock_wait_ms = 10000 end
if barrier then
  assert(vim.fn.writefile({}, barrier .. "." .. assert(vim.env.RECIPES_WORKER_ID)) == 0)
  assert(vim.wait(10000, function() return vim.uv.fs_stat(barrier) ~= nil end, 1), "worker barrier timed out")
end
local sequence = vim.split(assert(vim.env.RECIPES_WORKER_SEQUENCE), ",", { plain = true })
for _ = 1, assert(tonumber(vim.env.RECIPES_WORKER_RUNS)) do
  local results = helpers.run(buffer, sequence)
  local last = results[#results]
  io.stdout:write((last == helpers.appended(sequence) and "hint" or last == helpers.result and "plain" or "other") .. "\n")
end
