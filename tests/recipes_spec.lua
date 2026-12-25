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

local helpers = dofile(root .. "/tests/helpers.lua")
local registry, result, appended = helpers.registry, helpers.result, helpers.appended
local session, start, finish, callback, emit, run =
  helpers.session, helpers.start, helpers.finish, helpers.callback, helpers.emit, helpers.run
require("straps.tools").register()
require("straps.editor").register()
local recipes = require("straps_recipes")
local hooks = { "hook.on_run_start", "hook.after_tool", "hook.on_run_end" }
local first = { "grep", "definition", "read_file" }
local second = { "read_file", "glob", "symbols" }
local guarded = { "glob", "symbols", "read_file" }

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
registry.define({ name = "tool.definition", kind = "tool", capability = "read", source = source }, { scope = shadow })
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

local store = require("straps_recipes.store")
local ffi = require("ffi")
local first_key = table.concat(first, " → ")

local function state_home()
  local dir = assert(vim.uv.fs_mkdtemp(vim.env.RECIPES_TEST_ROOT .. "/state-XXXXXX"))
  local saved = vim.env.XDG_STATE_HOME
  vim.env.XDG_STATE_HOME = dir
  return dir .. "/nvim/straps-recipes", function() vim.env.XDG_STATE_HOME = saved end
end

local function scalar(path, sql)
  local lib = ffi.load(vim.env.STRAPS_RECIPES_SQLITE_LIB)
  local db = ffi.new("sqlite3 *[1]")
  assert(lib.sqlite3_open_v2(path, db, 1, nil) == 0)
  local stmt = ffi.new("sqlite3_stmt *[1]")
  assert(lib.sqlite3_prepare_v2(db[0], sql, -1, stmt, nil) == 0)
  assert(lib.sqlite3_step(stmt[0]) == 100)
  local value = tonumber(lib.sqlite3_column_int64(stmt[0], 0))
  lib.sqlite3_finalize(stmt[0])
  lib.sqlite3_close(db[0])
  return value
end

local function reload()
  package.loaded["straps_recipes.hooks"] = nil
  package.loaded["straps_recipes.store"] = nil
end

project()
train(buffer, first)
reload()
expect_run(buffer, first, "stored history survives reloading the plugin modules", true)
reload()
expect_run(buffer, first, "a stored cooldown survives reloading the plugin modules")

local worker = root .. "/tests/fixtures/worker.lua"
local function spawn(path, runs, barrier, id, library)
  return vim.system({ vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE", "-l", worker }, { text = true, env = {
    RECIPES_WORKER_PROJECT = path, RECIPES_WORKER_SEQUENCE = table.concat(first, ","),
    RECIPES_WORKER_RUNS = tostring(runs), RECIPES_WORKER_BARRIER = barrier, RECIPES_WORKER_ID = id,
    STRAPS_RECIPES_SQLITE_LIB = library or vim.env.STRAPS_RECIPES_SQLITE_LIB } })
end
local function collect(process)
  local done = process:wait(20000)
  return { code = done.code, stderr = done.stderr, lines = vim.split(vim.trim(done.stdout or ""), "\n") }
end

local trained = project()
check(collect(spawn(trained, 2)), { code = 0, stderr = "", lines = { "plain", "plain" } }, "a worker process trains two runs")
expect_run(buffer, first, "history from another process qualifies a suggestion", true)

local consumed = project()
train(buffer, first)
check(collect(spawn(consumed, 1)), { code = 0, stderr = "", lines = { "hint" } }, "a worker process claims the suggestion")
expect_run(buffer, first, "a suggestion claimed by another process stays suppressed")

local relative_library = project()
train(buffer, first)
local refused = collect(spawn(relative_library, 1, nil, nil, "libsqlite3.so"))
refused.stderr = (refused.stderr or ""):match("straps%-recipes: [^\n]*")
check(refused, { code = 0, stderr = "straps-recipes: SQLite library must be an absolute path", lines = { "plain" } },
  "a relative SQLite library path is refused and suppresses the suggestion")

local raced = project()
train(buffer, first)
local barrier = assert(vim.uv.fs_mkdtemp(vim.env.RECIPES_TEST_ROOT .. "/barrier-XXXXXX")) .. "/open"
local racers = { spawn(raced, 1, barrier, "1"), spawn(raced, 1, barrier, "2") }
local ready = vim.wait(10000, function()
  return vim.uv.fs_stat(barrier .. ".1") ~= nil and vim.uv.fs_stat(barrier .. ".2") ~= nil
end, 1)
local lib = ffi.load(vim.env.STRAPS_RECIPES_SQLITE_LIB)
local holder = ffi.new("sqlite3 *[1]")
local function exec(sql)
  local stmt = ffi.new("sqlite3_stmt *[1]")
  assert(lib.sqlite3_prepare_v2(holder[0], sql, -1, stmt, nil) == 0)
  local rc = lib.sqlite3_step(stmt[0])
  lib.sqlite3_finalize(stmt[0])
  assert(rc == 101, sql)
end
assert(lib.sqlite3_open_v2(vim.fn.stdpath("state") .. "/straps-recipes/history.sqlite3", holder, 2, nil) == 0)
exec("BEGIN IMMEDIATE")
assert(vim.fn.writefile({}, barrier) == 0)
vim.wait(100)
exec("COMMIT")
lib.sqlite3_close(holder[0])
local outcomes, lines = vim.tbl_map(collect, racers), {}
check(ready, true, "both racing workers reach the barrier")
for _, outcome in ipairs(outcomes) do
  vim.list_extend(lines, outcome.lines)
  outcome.lines = nil
end
table.sort(lines)
check(outcomes, { { code = 0, stderr = "" }, { code = 0, stderr = "" } }, "racing worker processes exit cleanly")
check(lines, { "hint", "plain" }, "racing processes claim one suggestion between them")

local failing = project()
train(buffer, first)
local private = vim.fn.stdpath("state") .. "/straps-recipes"
assert(vim.uv.fs_chmod(private, 493))
local notices, notify = {}, vim.notify
vim.notify = function(message, level) notices[#notices + 1] = { message, level } end
local ran, results = pcall(run, buffer, first)
local ran_again = pcall(run, buffer, first)
vim.notify = notify
local direct = { pcall(store.claim, failing, first_key) }
assert(vim.uv.fs_chmod(private, 448))
local recorded = scalar(private .. "/history.sqlite3",
  "SELECT COUNT(*) FROM runs WHERE root='" .. vim.uv.fs_realpath(failing) .. "'")
check({ ran, ran_again }, { true, true }, "a storage failure raises no error")
check(#notices, 1, "two failed commits notify once")
check(notices[1] and notices[1][1]:find("could not save this run's tool sequences: unsafe private path: " .. private, 1, true) ~= nil,
  true, "the notice names the reason")
check(notices[1] and notices[1][2], vim.log.levels.WARN, "the notice is a warning")
check(results, vim.tbl_map(function() return result end, first), "a storage failure leaves every result unchanged")
check(not direct[1] and tostring(direct[2]):find("straps%-recipes: unsafe private path: ", 1) ~= nil, true,
  "the store rejects a private directory readable by group or others")
check(recorded, 2, "a run whose commit fails is dropped from history")

project()
train(buffer, both)
ctx = start(buffer)
assert(vim.uv.fs_chmod(private, 493))
local unsafe = emit(ctx, first)
assert(vim.uv.fs_chmod(private, 448))
local later = emit(ctx, second)
finish(ctx)
check({ unsafe, later }, { vim.tbl_map(function() return result end, first), vim.tbl_map(function() return result end, second) },
  "a storage failure suppresses suggestions for the rest of the run")

local fresh, restore = state_home()
project()
ctx = start(buffer)
emit(ctx, first)
local before = vim.uv.fs_stat(fresh .. "/history.sqlite3")
finish(ctx)
local after = vim.uv.fs_stat(fresh .. "/history.sqlite3")
restore()
check(before, nil, "a qualifying sequence without history does not create the database")
check(after ~= nil, true, "a successful run creates the database")

local function rejection(fn, ...)
  local ok, err = pcall(fn, ...)
  return not ok and tostring(err):match("straps%-recipes: [^\n]*$")
end
fresh, restore = state_home()
local valid = project()
local regular = valid .. "/file"
assert(vim.fn.writefile({}, regular) == 0)
local rejections = {}
for _, fixture in ipairs({
  { store.claim, "relative", first_key },
  { store.claim, valid, "grep → grep → read_file" },
  { store.claim, valid, "grep → definition → tree" },
  { store.claim, valid, "grep → definition" },
  { store.claim, valid, "grep → definition → read_file → glob" },
  { store.commit, "relative", {} },
  { store.commit, valid, { "grep → definition → tree" } },
  { store.claim, regular, first_key },
  { store.commit, regular, {} },
}) do
  rejections[#rejections + 1] = rejection(unpack(fixture))
end
local absent = vim.uv.fs_stat(vim.fs.dirname(fresh))
restore()
check(rejections, { "straps-recipes: invalid project root", "straps-recipes: invalid sequence",
  "straps-recipes: invalid sequence", "straps-recipes: invalid sequence", "straps-recipes: invalid sequence",
  "straps-recipes: invalid project root", "straps-recipes: invalid sequence",
  "straps-recipes: project root is not a directory", "straps-recipes: project root is not a directory" }, "the store validates before opening storage")
check(absent, nil, "rejected calls create no state directory")

fresh, restore = state_home()
local pruned = project()
for _ = 1, 17 do store.commit(pruned, { first_key }) end
local database = fresh .. "/history.sqlite3"
local orphans = scalar(database, "SELECT COUNT(*) FROM sequences WHERE run NOT IN (SELECT id FROM runs)")
local kept = scalar(database, "SELECT COUNT(*) FROM sequences")
local modes = { bit.band(vim.uv.fs_stat(fresh).mode, 511), bit.band(vim.uv.fs_stat(database).mode, 511) }
restore()
check(orphans, 0, "pruning a run deletes its sequences")
check(kept, 16, "the store keeps sequences for the newest 16 runs")
check(modes, { 448, 384 }, "the straps-recipes directory is 0700 and the database is 0600")

fresh, restore = state_home()
local typed = project()
local spelling = "int (*)(int)"
local function next_type_id()
  spelling = spelling .. " "
  return tonumber(ffi.typeof(spelling))
end
store.commit(typed, { first_key })
local first_id = next_type_id()
local second_id = next_type_id()
for _ = 1, 60 do store.commit(typed, { first_key }) end
local growth = next_type_id() - second_id
restore()
check(second_id > first_id, true, "the probe creates a type at each call")
check(growth, second_id - first_id, "60 commits create no FFI type")

fresh, restore = state_home()
local expiring = project()
store.commit(expiring, { first_key })
store.commit(expiring, { first_key })
local claimed = store.claim(expiring, first_key)
local stored = {}
for count = 1, 16 do
  store.commit(expiring, {})
  if count >= 15 then stored[#stored + 1] = scalar(fresh .. "/history.sqlite3", "SELECT COUNT(*) FROM suggestions") end
end
restore()
check(claimed, true, "a direct claim records the suggestion")
check(stored, { 1, 0 }, "a commit deletes a suggestion once 16 later runs exist")

fresh, restore = state_home()
local cooling, busy = project(), project()
store.commit(cooling, { first_key })
store.commit(cooling, { first_key })
local cooling_claim = store.claim(cooling, first_key)
for _ = 1, 16 do store.commit(busy, {}) end
local blocked = store.claim(cooling, first_key)
local remaining = scalar(fresh .. "/history.sqlite3", "SELECT COUNT(*) FROM suggestions")
store.commit(cooling, {})
local cooling_runs = scalar(fresh .. "/history.sqlite3", "SELECT COUNT(*) FROM runs WHERE root='" .. vim.uv.fs_realpath(cooling) .. "'")
restore()
check({ cooling_claim, blocked, remaining }, { true, false, 1 }, "runs in another project do not end a cooldown")
check(cooling_runs, 3, "runs in another project do not prune history")

local function unsafe(prepare)
  local dir, done = state_home()
  local path = project()
  store.commit(path, { first_key })
  store.commit(path, { first_key })
  local database = dir .. "/history.sqlite3"
  prepare(dir, database)
  local outcome = { rejection(store.claim, path, first_key), rejection(store.commit, path, {}) }
  done()
  return outcome
end
local unsafe_path = "straps%-recipes: unsafe private path: "
local outcomes_by_case = {
  unsafe(function(_, database) assert(vim.uv.fs_chmod(database, 416)) end),
  unsafe(function(_, database) assert(vim.uv.fs_chmod(database, 388)) end),
  unsafe(function(dir) assert(vim.uv.fs_chmod(dir, 488)) end),
  unsafe(function(dir) assert(vim.uv.fs_chmod(dir, 453)) end),
  unsafe(function(_, database) assert(vim.uv.fs_link(database, database .. ".link")) end),
  unsafe(function(_, database) assert(vim.uv.fs_unlink(database)); assert(vim.fn.writefile({}, database .. ".target") == 0); assert(vim.uv.fs_chmod(database .. ".target", 384)); assert(vim.uv.fs_symlink(database .. ".target", database)) end),
  unsafe(function(_, database) assert(vim.fn.writefile({}, database .. "-journal") == 0); assert(vim.uv.fs_chmod(database .. "-journal", 420)) end),
  unsafe(function(_, database) assert(vim.fn.writefile({}, database .. "-wal") == 0); assert(vim.uv.fs_chmod(database .. "-wal", 420)) end),
  unsafe(function(_, database) assert(vim.fn.writefile({}, database .. "-shm") == 0); assert(vim.uv.fs_chmod(database .. "-shm", 420)) end),
  unsafe(function(dir) assert(vim.uv.fs_chmod(vim.fs.dirname(dir), 504)) end),
  unsafe(function(dir) assert(vim.uv.fs_chmod(vim.fs.dirname(dir), 495)) end),
}
local matched = vim.tbl_map(function(outcome)
  return vim.tbl_map(function(message) return type(message) == "string" and message:find("^" .. unsafe_path) ~= nil
    or message == "straps-recipes: unsafe state directory" end, outcome)
end, outcomes_by_case)
check(matched, vim.tbl_map(function() return { true, true } end, outcomes_by_case),
  "the store rejects group- or other-readable database and directory, a hard link, a symlink, readable journal, WAL and shared-memory files, and a group- or other-writable state directory")
check(#matched, 11, "every unsafe storage case ran")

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
