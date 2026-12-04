local M = {}
local registry = require('straps.registry')
local installed = {}
local hooks = {
  on_run_start = { 'start', 'ctx' },
  after_tool = { 'observe', 'name, input, result, ok, ctx' },
  on_run_end = { 'finish', 'ctx, reason' },
}

function M.setup()
  assert(not registry.active_scope(), 'straps-recipes: setup requires trusted configuration')
  assert(registry.get('fn.capability'), 'straps-recipes: run Straps setup first')
  for event in pairs(hooks) do
    local key = 'hook.' .. event .. '.recipes'
    assert(vim.deep_equal(registry.get(key), installed[key]), 'straps-recipes: registry collision at ' .. key)
  end
  for event, spec in pairs(hooks) do
    local key = 'hook.' .. event .. '.recipes'
    if not installed[key] then
      registry.define({ name = key, kind = 'hook', doc = 'Suggest recurring project workflows.',
        source = ('return function(%s) return require("straps_recipes.hooks").%s(%s) end'):format(spec[2], spec[1], spec[2]),
      }, { scope = 'global' })
      installed[key] = registry.get(key)
    end
  end
end

return M
