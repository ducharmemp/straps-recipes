local root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
vim.opt.rtp:prepend(vim.env.STRAPS_ROOT)
vim.opt.rtp:prepend(root)

local assertions = 0
local inverted = tonumber(vim.env.STRAPS_RECIPES_INVERT)
local function check(actual, expected, message)
  assertions = assertions + 1
  local matches = vim.deep_equal(actual, expected)
  if assertions == inverted then
    assert(not matches, ("COUNTERFACTUAL %d: %s"):format(assertions, message))
  end
  assert(matches, ("%s: expected %s, received %s"):format(message, vim.inspect(expected), vim.inspect(actual)))
end

local registry = require("straps.registry")
require("straps.tools").register()
require("straps.editor").register()
local recipes = require("straps_recipes")
local hooks = { "hook.on_run_start", "hook.after_tool", "hook.on_run_end" }
local first = { "grep", "definition", "read_file" }
local second = { "read_file", "glob", "symbols" }
local guarded = { "glob", "symbols", "read_file" }
local result = "Original output\n\nsecond line\n"
local function appended(sequence)
  return result .. ("\n[straps-recipes] %s also occurred in two earlier successful runs in this project. "
    .. "If these steps serve the same purpose, consider proposing a tool in .straps.lua "
    .. "for the operation or a skill for when and how to use it."):format(table.concat(sequence, " → "))
end

for _, name in ipairs(hooks) do
  check(registry.get(name .. ".recipes"), nil, "requiring recipes does not install " .. name)
end
recipes.setup()
local installed = {}
for _, name in ipairs(hooks) do
  installed[name] = assert(registry.get(name .. ".recipes"))
end
recipes.setup()
for _, name in ipairs(hooks) do
  check(registry.get(name .. ".recipes").identity, installed[name].identity, "repeated setup preserves " .. name)
end
for _, name in ipairs({ "grep", "definition", "read_file", "glob", "symbols", "tree" }) do
  check(registry.is_default("tool." .. name), true, "fixture uses the default " .. name)
end

local function cwd(path)
  vim.cmd.cd(vim.fn.fnameescape(path))
end

local function project()
  local path = vim.env.RECIPES_TEST_ROOT .. "/" .. vim.fn.fnamemodify(vim.fn.tempname(), ":t")
  vim.fn.mkdir(path .. "/.git", "p")
  vim.fn.mkdir(path .. "/subdir", "p")
  cwd(path)
  return path
end

local function session(parent, kind)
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

local function start(buffer)
  local cancelled = false
  local ctx = { bufnr = buffer, cancelled = function() return cancelled end }
  lifecycle("hook.on_run_start", ctx)
  return ctx, function() cancelled = true end
end

local function finish(ctx, reason)
  lifecycle("hook.on_run_end", ctx, reason or "ok")
end

local function callback(ctx, name, ok)
  local active = registry.set_active_scope(ctx.bufnr)
  local input = { path = "private-input", pattern = "private-pattern" }
  if ok == nil then ok = true end
  local text = result
  for _, entry in ipairs(registry.hook_entries("hook.after_tool")) do
    local next_result = registry.call(entry.name, name, input, text, ok, ctx)
    if next_result ~= nil then text = next_result end
  end
  local visible, success, withheld = registry.after_guards(name, input, text, ok, ctx)
  registry.set_active_scope(active)
  return visible, success, withheld
end

local function emit(ctx, sequence)
  local results = {}
  for index, name in ipairs(sequence) do results[index] = callback(ctx, name) end
  return results
end

local function run(buffer, sequence, reason)
  local ctx, cancel = start(buffer)
  local results = emit(ctx, sequence)
  if reason == "cancelled" then cancel() end
  finish(ctx, reason)
  return results
end

local function expect_run(buffer, sequence, message, hinted, reason)
  local expected = vim.tbl_map(function() return result end, sequence)
  if hinted then expected[#expected] = appended(sequence) end
  check(run(buffer, sequence, reason), expected, message)
end

local function train(buffer, sequence)
  expect_run(buffer, sequence, "first occurrence has no earlier runs")
  expect_run(buffer, sequence, "second occurrence has one earlier run")
end

project()
local buffer = session()
local other = session()
do
  vim.env.RECIPES_ALIAS = 'real'
  local base = project()
  for _, component in ipairs({ '$RECIPES_ALIAS', 'real' }) do
    local dir = base .. '/' .. component
    if not vim.uv.fs_stat(dir .. '/.git') then
      assert(vim.uv.fs_mkdir(dir, 448))
      assert(vim.uv.fs_mkdir(dir .. '/.git', 448))
    end
    vim.env.RECIPES_ALIAS = nil
    cwd(dir)
    vim.env.RECIPES_ALIAS = 'real'
    check(vim.fn.getcwd(), dir, 'fixture enters literal directory')
    if component == 'real' then expect_run(buffer, first, 'literal dollar path has separate history') else train(buffer, first) end
  end
  project()
end
expect_run(buffer, { "grep", "definition", "read_file", "grep", "definition", "read_file" },
  "two occurrences in the first run cannot cause a hint in that run")
expect_run(other, first, "two occurrences in one earlier run do not count as two earlier runs")
recipes.setup()
expect_run(buffer, { "definition", "read_file", "grep" }, "callback order distinguishes permutations")
expect_run(other, first, "two earlier runs in the project qualify and setup preserves history", true)

for _, fixture in ipairs({
  { { "grep", "tree", "definition", "read_file" }, "a read of an unlisted default tool interrupts the sequence" },
  { { "grep", "definition", "grep" }, "a repeated tool does not qualify as three distinct tools" },
  { { "grep", "definition" }, "a two-tool sequence does not qualify" },
}) do
  project()
  train(buffer, fixture[1])
  expect_run(buffer, fixture[1], fixture[2])
  expect_run(buffer, first, fixture[2] .. " during training")
end

project()
for _ = 1, 2 do
  run(buffer, { "grep", "definition" })
  run(buffer, { "read_file" })
end
expect_run(buffer, first, "callbacks from different runs do not form a sequence")

project()
for _ = 1, 2 do
  local ctx = start(buffer)
  emit(ctx, { "grep", "definition" })
  check(callback(ctx, "glob", false), result, "failed callback leaves its result unchanged")
  emit(ctx, { "read_file" })
  finish(ctx)
end
expect_run(buffer, first, "failed callback interrupts the sequence during training")
train(other, second)
local ctx = start(buffer)
check(emit(ctx, { "read_file", "glob" }), { result, result }, "partial match does not append")
check(callback(ctx, "symbols", false), result, "failed final callback cannot emit a hint")
check(callback(ctx, "symbols"), result, "failed final callback clears the partial match")
check(emit(ctx, second), { result, result, appended(second) }, "a fresh match after failure can append")
finish(ctx)

project()
expect_run(buffer, first, "cancelled run has no hint", false, "cancelled")
expect_run(buffer, first, "failed run has no hint", false, "error")
train(buffer, first)
expect_run(buffer, first, "failed and cancelled runs do not contribute history", true)

project()
local cancelled_ctx, cancel = start(other)
emit(cancelled_ctx, first)
cancel()
finish(cancelled_ctx, "ok")
train(buffer, first)
cancelled_ctx, cancel = start(other)
emit(cancelled_ctx, { "grep", "definition" })
cancel()
check(callback(cancelled_ctx, "read_file"), result, "a matching callback after cancellation cannot emit")
finish(cancelled_ctx, "ok")
expect_run(buffer, first, "a cancelled context cannot train or consume the advisory", true)

project()
local shadow = session()
local source = assert(registry.get("tool.definition")).source
registry.define({ name = "tool.definition", kind = "tool", read = true, source = source }, { scope = shadow })
registry.set_active_scope(shadow)
check(registry.is_default("tool.definition"), false, "an identical source and name in a session shadow are non-default")
registry.set_active_scope(nil)
train(shadow, first)
expect_run(shadow, first, "the shadow does not qualify for a hint")
train(buffer, first)
expect_run(shadow, first, "the shadow cannot match prior default observations")
expect_run(buffer, first, "the unaffected default identity can match", true)

local original = project()
train(buffer, first)
local separate = project()
expect_run(buffer, first, "history stays separate in a different project using the same session")
cwd(original)
ctx = start(buffer)
check(emit(ctx, { "grep", "definition" }), { result, result }, "match before changing project is partial")
cwd(separate)
check(callback(ctx, "read_file"), result, "changing projects during a run prevents emission")
finish(ctx)
cwd(original)
ctx = start(buffer)
emit(ctx, { "grep", "definition" })
cwd(original .. "/subdir")
check(callback(ctx, "read_file"), result, "changing cwd within one project during a run prevents emission")
finish(ctx)
expect_run(buffer, first, "complete runs from different directories under the same root share history", true)

project()
ctx = start(buffer)
emit(ctx, first)
local saved = vim.fn.getcwd()
cwd(saved .. "/subdir")
finish(ctx)
cwd(saved)
train(buffer, first)
expect_run(buffer, first, "a cwd change at completion prevents training", true)

project()
local child = session(buffer)
local gated = session()
registry.grant(gated, "spawn:gated")
local ordinary = session(nil, "ordinary")
local unscoped = session(nil, "unscoped")
train(buffer, first)
for _, fixture in ipairs({ { child, "child" }, { gated, "gated" }, { ordinary, "non-session" }, { unscoped, "unscoped" } }) do
  expect_run(fixture[1], first, fixture[2] .. " contexts cannot receive the project advisory")
end
for _, fixture in ipairs({ { "straps.contextual", "status" }, { "straps.authorization", "snapshot" } }) do
  local module, method = require(fixture[1]), fixture[2]
  local original_method = module[method]
  module[method] = function(bufnr)
    if bufnr == buffer then return { status = "active" } end
    return original_method(bufnr)
  end
  expect_run(buffer, first, fixture[1] .. " state excludes an otherwise eligible context")
  module[method] = original_method
end
vim.cmd.lcd(vim.fn.fnameescape(vim.fn.getcwd() .. "/subdir"))
expect_run(buffer, first, "a local cwd cannot receive the project advisory")
cwd(vim.fn.getcwd(-1, -1))
expect_run(buffer, first, "eligible context can still receive the advisory", true)

project()
local both = { "grep", "definition", "read_file", "tree", "read_file", "glob", "symbols" }
train(buffer, both)
local cancel_emission
ctx, cancel_emission = start(buffer)
check(emit(ctx, first), { result, result, appended(first) }, "first matching sequence emits")
check(emit(ctx, second), { result, result, result }, "a different trained sequence cannot emit again in the same run")
cancel_emission()
finish(ctx, "cancelled")
for count = 1, 15 do
  expect_run(buffer, first, "cooldown before successful completion " .. count)
end
expect_run(buffer, first, "cancelled probe does not advance cooldown", false, "cancelled")
expect_run(buffer, first, "failed probe does not advance cooldown", false, "error")
expect_run(buffer, first, "cooldown before successful completion 16")
expect_run(buffer, first, "cooldown expires after 16 successful completions", true)
for _ = 1, 15 do run(buffer, first) end
expect_run(buffer, first, "successful emitting run counts as one cooldown completion", true)

project()
train(buffer, first)
for _ = 1, 15 do run(buffer, {}) end
expect_run(buffer, first, "the oldest of two occurrences expires after 16 successful runs")

project()
train(buffer, guarded)
_G.recipes_guard_input = nil
registry.define({ name = "hook.guard.recipes_test", kind = "hook", source = [[
return function(op, name, _, text)
  if op == "after" and name == "read_file" then
    _G.recipes_guard_input = text
    return false, "test guard withheld the result"
  end
end
]] }, { scope = "global" })
ctx = start(buffer)
emit(ctx, { "glob", "symbols" })
local visible, success, withheld = callback(ctx, "read_file")
check(_G.recipes_guard_input, appended(guarded), "after-guard receives the tool result with the advisory appended")
check(visible, "blocked by hook.guard.recipes_test: test guard withheld the result", "guard controls the visible text")
check(success, false, "guard reports failure")
check(withheld, true, "guard withholds the result")
finish(ctx)

print(("PASS %d assertions"):format(assertions))
