-- Optional, menu-local P17 residual. All features are available before
-- selection. Scores are used only for the swap, never fed into decoding.
local M = {}
local CACHE_LIMIT = 128

local function bounded(x)
  return type(x) == "number" and x > -20000000 and x < 20000000
end

-- The alias projection stores key!id!weight records. Use the first
-- numeric record, exactly as in training. Absence contributes zero.
local function weight(key, triple, cache, reverse)
  local value = cache.entries[key]
  if value ~= nil then return value end
  local record = reverse:lookup(key)
  if triple then
    value = record ~= "" and 1 or 0
  else
    local w = tonumber(record:match("!%d+!(%S+)"))
    value = bounded(w) and math.max(0, 16 + math.floor(w)) or 0
  end
  if cache.size == CACHE_LIMIT then cache.entries, cache.size = {}, 0 end
  cache.entries[key], cache.size = value, cache.size + 1
  return value
end

-- Iterate the UTF-8 surface directly, including on older Lua bindings.
-- The support feature compares byte positions, including the row itself.
local glyph = "()([%z\1-\127\194-\244][\128-\191]*)"
local function score(rows, i, limit, keys, cache, reverse)
  local row = rows[i]
  local length, singles, pairs, triples, votes = 0, 0, 0, 0, 0
  local first, second
  for pos, c in row.text:gmatch(glyph) do
    length = length + 1
    singles = singles + weight(c, false, cache, reverse)
    if second then pairs = pairs + weight(second .. c, false, cache, reverse) end
    if first then triples = triples + weight(first .. second .. c, true, cache, reverse) end
    first, second = second, c
    for k = 1, limit do
      if rows[k].text:sub(pos, pos + #c - 1) == c then votes = votes + 1 end
    end
  end
  local shape = row.node.shaped
  local hinge = math.max(0, -7263 * length + 3609 * shape + 1724 * keys + 5374)
  return row.score - 18787 * length - 6461 * shape - row.node.compatibility
    - 2139 * (row.complete or 0) + (i == 1 and 821 or 0)
    + 303 * math.floor(8 * votes / length) + 485 * pairs + 5429 * triples
    + 113 * singles + hinge
end

-- Only the sorted, complete native head enters this function. Reject the
-- whole edit if it might override a user choice or an assigned priority.
function M.reorder(rows, keys, reverse, shared)
  local limit = math.min(5, #rows)
  -- A short code can be both a phrase abbreviation and a shaped glyph.
  -- Keep the native head before the length term can favor the glyph.
  if keys < 4 or limit < 2 or rows[1].score == rows[2].score or not reverse then return end
  local seen = {}
  for i = 1, limit do
    local r = rows[i]
    local node, text = r.node, r.text
    if r.protected or r.learned or r.user ~= 0 or not node
        or not bounded(r.score) or not bounded(node.shaped) or not bounded(node.compatibility)
        or (r.complete ~= nil and not bounded(r.complete))
        or type(text) ~= "string" or text == "" or seen[text]
        or (utf8 and not utf8.len(text)) then return end
    seen[text] = true
  end
  -- Cache only dictionary features for one to three glyphs. The translator
  -- owns this snapshot. No input, user rewards, candidate objects or ranks.
  local cache = shared and shared.neural
  if not cache or cache.reverse ~= reverse then
    cache = {reverse = reverse, entries = {}, size = 0}
    if shared then shared.neural = cache end
  end
  local winner, best = 1, nil
  for i = 1, limit do
    local value = score(rows, i, limit, keys, cache, reverse)
    if not best or value > best then winner, best = i, value end
  end
  rows[1], rows[winner] = rows[winner], rows[1]
end

return M
