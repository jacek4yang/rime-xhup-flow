-- Read-only exact prefix membership. Full native rows, weight and ID remain
-- owned by the existing Rime dictionary.
local M = {}
function M.open(data, identity)
  if type(data) ~= "table" or data.policy ~= "xhup-exact-sound-prefix-v1"
    or type(identity) ~= "string" or #identity ~= 64 or data.identity ~= identity
    or type(data.widths) ~= "table" then return nil end
  local widths = data.widths
  return function(code)
    local size = #code
    local row = widths[size]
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
