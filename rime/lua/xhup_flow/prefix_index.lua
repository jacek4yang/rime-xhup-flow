-- Read-only exact prefix membership. Full native rows, weight and ID remain
-- owned by the existing Rime dictionary.
local M = {}
function M.open(data, identity)
  if type(data) ~= "table" or data.policy ~= "xhup-exact-sound-prefix-v3"
    or type(identity) ~= "string" or #identity ~= 64 or data.identity ~= identity
    or type(data.widths) ~= "table" or type(data.pages) ~= "table"
    or type(data.slots) ~= "table" or #data.pages ~= 48 then return nil end
  for key, slot in pairs(data.slots) do
    if type(key) ~= "string" or #key ~= 2 or type(slot) ~= "number"
      or slot % 1 ~= 0 or not data.pages[slot] then return nil end
  end
  for _, reader in ipairs(data.pages) do if type(reader) ~= "function" then return nil end end
  local widths, pages = data.widths, {}
  return function(code)
    local size = #code
    local row = widths[size]
    if size == 6 or size == 8 then
      local slot = data.slots[code:sub(1, 2)]
      if not slot then return false end
      local page = pages[slot]
      if not page then
        page = data.pages[slot]()
        assert(type(page) == "table", "invalid prefix index page")
        pages[slot] = page
      end
      row = page[size]
    end
    local packed = row and row[code:sub(1, 2)]
    if not packed then return false end
    local stride = size - 2
    if stride == 0 then return true end
    local low, high = 0, #packed / stride - 1
    local suffix = code:sub(3)
    while low <= high do
      local mid = math.floor((low + high) / 2)
      local i = mid * stride + 1
      local found = packed:sub(i, i + stride - 1)
      if found == suffix then return true end
      if found < suffix then low = mid + 1 else high = mid - 1 end
    end
    return false
  end
end
return M
