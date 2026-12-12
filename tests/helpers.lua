local registry = require("straps.registry")
local M = { registry = registry, result = "Original output\n\nsecond line\n" }

function M.appended(sequence)
  return M.result .. ("\n[straps-recipes] %s also occurred in two earlier successful runs in this project. "
    .. "If these steps serve the same purpose, consider proposing a tool in .straps.lua "
    .. "for the operation or a skill for when and how to use it."):format(table.concat(sequence, " → "))
end

function M.session(parent, kind)
  local buffer = vim.api.nvim_create_buf(false, true)
  if kind ~= "ordinary" then vim.b[buffer].straps_session = true end
  if kind ~= "unscoped" then registry.ensure_scope(buffer, parent) end
  return buffer
end

local function lifecycle(name, ctx, ...)
  local active = registry.set_active_scope(ctx.bufnr)
  registry.call(name .. ".recipes", ctx, ...)
  registry.set_active_scope(active)
end

function M.start(buffer)
  local cancelled = false
  local ctx = { bufnr = buffer, cancelled = function() return cancelled end }
  lifecycle("hook.on_run_start", ctx)
  return ctx, function() cancelled = true end
end

function M.finish(ctx, reason)
  lifecycle("hook.on_run_end", ctx, reason or "ok")
end

function M.callback(ctx, name, ok)
  local active = registry.set_active_scope(ctx.bufnr)
  local input = { path = "private-input", pattern = "private-pattern" }
  if ok == nil then ok = true end
  local text = M.result
  for _, entry in ipairs(registry.hook_entries("hook.after_tool")) do
    local next_result = registry.call(entry.name, name, input, text, ok, ctx)
    if next_result ~= nil then text = next_result end
  end
  local visible, success, withheld = registry.after_guards(name, input, text, ok, ctx)
  registry.set_active_scope(active)
  return visible, success, withheld
end

function M.emit(ctx, sequence)
  local results = {}
  for index, name in ipairs(sequence) do results[index] = M.callback(ctx, name) end
  return results
end

function M.run(buffer, sequence, reason)
  local ctx, cancel = M.start(buffer)
  local results = M.emit(ctx, sequence)
  if reason == "cancelled" then cancel() end
  M.finish(ctx, reason)
  return results
end

return M
