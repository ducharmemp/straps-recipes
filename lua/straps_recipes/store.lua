local ffi = require('ffi')
local uv = vim.uv or vim.loop
local M = { lock_wait_ms = 250 }
local sqlite
local window = 16
local allowed = { grep = true, definition = true, read_file = true, glob = true, symbols = true }

ffi.cdef([[
typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;
int sqlite3_open_v2(const char *, sqlite3 **, int, const char *);
int sqlite3_close(sqlite3 *);
int sqlite3_busy_timeout(sqlite3 *, int);
const char *sqlite3_errmsg(sqlite3 *);
int sqlite3_prepare_v2(sqlite3 *, const char *, int, sqlite3_stmt **, const char **);
int sqlite3_bind_text(sqlite3_stmt *, int, const char *, int, void (*)(void *));
int sqlite3_bind_int64(sqlite3_stmt *, int, int64_t);
int sqlite3_step(sqlite3_stmt *);
int sqlite3_finalize(sqlite3_stmt *);
int64_t sqlite3_column_int64(sqlite3_stmt *, int);
int sqlite3_changes(sqlite3 *);
]])

local copy_text = ffi.cast('void (*)(void *)', -1)

local function library()
  if not sqlite then
    local name = vim.env.STRAPS_RECIPES_SQLITE_LIB or 'sqlite3'
    if name ~= 'sqlite3' and (name:sub(1, 1) ~= '/' or name:find('%z')) then
      error('straps-recipes: SQLite library must be an absolute path')
    end
    sqlite = ffi.load(name)
  end
  return sqlite
end

local function project(root)
  if type(root) ~= 'string' or root:sub(1, 1) ~= '/' or root:find('%z') then
    error('straps-recipes: invalid project root')
  end
  local real = uv.fs_realpath(root)
  local stat = real and uv.fs_stat(real)
  if not stat or stat.type ~= 'directory' then error('straps-recipes: project root is not a directory') end
  return real
end

local function sequence(key)
  if type(key) ~= 'string' then error('straps-recipes: invalid sequence') end
  local names, seen = vim.split(key, ' → ', { plain = true }), {}
  if #names ~= 3 then error('straps-recipes: invalid sequence') end
  for _, name in ipairs(names) do
    if not allowed[name] or seen[name] then error('straps-recipes: invalid sequence') end
    seen[name] = true
  end
  return key
end

local function check_private(path, kind)
  local stat, err = uv.fs_lstat(path)
  if not stat then
    if err and not err:find('ENOENT', 1, true) then error(err) end
    return false
  end
  if stat.type ~= kind or stat.uid ~= uv.getuid() or bit.band(stat.mode, 63) ~= 0
    or (kind == 'file' and stat.nlink ~= 1) then
    error('straps-recipes: unsafe private path: ' .. path)
  end
  return true
end

local function database_path(create)
  local base = vim.fn.stdpath('state')
  if not uv.fs_stat(base) then
    if not create then return end
    vim.fn.mkdir(base, 'p', 448)
  end
  local base_stat = uv.fs_stat(base)
  if not base_stat or base_stat.type ~= 'directory' or base_stat.uid ~= uv.getuid()
    or bit.band(base_stat.mode, 18) ~= 0 then error('straps-recipes: unsafe state directory') end
  local dir = base .. '/straps-recipes'
  if not check_private(dir, 'directory') then
    if not create then return end
    local ok, err = uv.fs_mkdir(dir, 448)
    if not ok and not tostring(err):find('EEXIST', 1, true) then error(err) end
    check_private(dir, 'directory')
  end
  local path = dir .. '/history.sqlite3'
  if not check_private(path, 'file') then
    if not create then return end
    local fd, err = uv.fs_open(path, 'wx', 384)
    if fd then uv.fs_close(fd)
    elseif not tostring(err):find('EEXIST', 1, true) then error(err) end
    check_private(path, 'file')
  end
  for _, suffix in ipairs({ '-journal', '-wal', '-shm' }) do check_private(path .. suffix, 'file') end
  return path
end

local function statement(db, sql, args, collect)
  local lib = library()
  local ptr = ffi.new('sqlite3_stmt *[1]')
  local rc = lib.sqlite3_prepare_v2(db, sql, -1, ptr, nil)
  if rc ~= 0 then error('straps-recipes: ' .. ffi.string(lib.sqlite3_errmsg(db))) end
  local stmt = ptr[0]
  local ok, result = pcall(function()
    for i, value in ipairs(args or {}) do
      if type(value) == 'string' then
        rc = lib.sqlite3_bind_text(stmt, i, value, #value, copy_text)
      else
        rc = lib.sqlite3_bind_int64(stmt, i, value)
      end
      if rc ~= 0 then error('straps-recipes: SQLite bind failed') end
    end
    local rows = {}
    while true do
      rc = lib.sqlite3_step(stmt)
      if rc == 101 then return rows end
      if rc ~= 100 then error('straps-recipes: ' .. ffi.string(lib.sqlite3_errmsg(db))) end
      if collect then rows[#rows + 1] = collect(stmt, lib) end
    end
  end)
  lib.sqlite3_finalize(stmt)
  if not ok then error(result, 0) end
  return result
end

local function connection(path, fn)
  local lib = library()
  local ptr = ffi.new('sqlite3 *[1]')
  local rc = lib.sqlite3_open_v2(path, ptr, 2 + 0x1000000, nil)
  local db = ptr[0]
  if rc ~= 0 then
    local err = db ~= nil and ffi.string(lib.sqlite3_errmsg(db)) or 'SQLite open failed'
    if db ~= nil then lib.sqlite3_close(db) end
    error('straps-recipes: ' .. err)
  end
  local ok, a = pcall(function()
    if lib.sqlite3_busy_timeout(db, M.lock_wait_ms) ~= 0 then error('straps-recipes: SQLite busy timeout failed') end
    statement(db, 'PRAGMA trusted_schema=OFF')
    statement(db, 'PRAGMA foreign_keys=ON')
    return fn(db)
  end)
  lib.sqlite3_close(db)
  if not ok then error(a, 0) end
  return a
end

local function transaction(db, fn)
  statement(db, 'BEGIN IMMEDIATE')
  local ok, result = pcall(fn)
  if not ok then pcall(statement, db, 'ROLLBACK'); error(result, 0) end
  statement(db, 'COMMIT')
  return result
end

local active = '(SELECT COUNT(*) FROM runs r WHERE r.root=suggestions.root AND r.id>suggestions.after)<' .. window

function M.commit(root, keys)
  root = project(root)
  if type(keys) ~= 'table' or getmetatable(keys) then error('straps-recipes: invalid sequences') end
  for _, key in ipairs(keys) do sequence(key) end
  return connection(database_path(true), function(db)
    transaction(db, function()
      statement(db, 'CREATE TABLE IF NOT EXISTS runs (id INTEGER PRIMARY KEY AUTOINCREMENT, root TEXT NOT NULL)')
      statement(db, 'CREATE INDEX IF NOT EXISTS runs_root ON runs(root,id)')
      statement(db, [[CREATE TABLE IF NOT EXISTS sequences (run INTEGER NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
        key TEXT NOT NULL, PRIMARY KEY(run,key))]])
      statement(db, [[CREATE TABLE IF NOT EXISTS suggestions (root TEXT NOT NULL, key TEXT NOT NULL,
        after INTEGER NOT NULL, PRIMARY KEY(root,key))]])
      statement(db, 'INSERT INTO runs(root) VALUES (?)', { root })
      local run = tonumber(statement(db, 'SELECT last_insert_rowid()', nil,
        function(stmt, lib) return lib.sqlite3_column_int64(stmt, 0) end)[1])
      for _, key in ipairs(keys) do
        statement(db, 'INSERT OR IGNORE INTO sequences(run,key) VALUES (?,?)', { run, key })
      end
      statement(db, 'DELETE FROM runs WHERE root=?1 AND id NOT IN (SELECT id FROM runs WHERE root=?1 ORDER BY id DESC LIMIT '
        .. window .. ')', { root })
      statement(db, 'DELETE FROM suggestions WHERE root=? AND NOT ' .. active, { root })
    end)
  end)
end

function M.claim(root, key)
  root, key = project(root), sequence(key)
  local path = database_path(false)
  if not path then return false end
  return connection(path, function(db)
    return transaction(db, function()
      statement(db, [[INSERT INTO suggestions(root,key,after)
        SELECT ?1, ?2, (SELECT COALESCE(MAX(id),0) FROM runs WHERE root=?1)
        WHERE (SELECT COUNT(*) FROM sequences s JOIN runs u ON u.id=s.run WHERE u.root=?1 AND s.key=?2)>=2
        ON CONFLICT(root,key) DO UPDATE SET after=excluded.after WHERE NOT ]] .. active, { root, key })
      return library().sqlite3_changes(db) == 1
    end)
  end)
end

return M
