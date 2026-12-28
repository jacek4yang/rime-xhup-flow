-- Test ranking and native identity separately from the live selection suite.
dofile("tests/lua/runtime_path.lua")
local policy = require("xhup_flow.joint_policy")
local search = require("xhup_flow.joint_decoder")
local checks = 0
local function check(value, message) assert(value, message); checks = checks + 1 end
local function stream(values)
  return function()
    local i = 0
    return function() i = i + 1; return values[i] end
  end
end
DictEntry = function() return {code={push=function(t,id) t[#t+1]=id end}} end
Phrase = function(owner, kind, start, finish, entry)
  local phrase = {start=start, _end=finish, text=entry.text, type=kind, owner=owner}
  phrase.toCandidate = function() return phrase end
  return phrase
end
local function proposal(text, finish, kind, quality)
  return {text=text, start=7, _end=7+finish, type=kind or "table", quality=quality}
end
local function node(keys, text, value)
  return { finish=#keys, surface=text, count=1, score=value, lexical=value, context=0,
           previous={}, edge={keys=keys, text=text, codes={1}, native_key="a ",
               word=utf8.len(text)>1, source="canonical"} }
end
local function rank(code, nodes, exact, candidates, fixed, user, dictionary, offset)
  local start = offset or 7
  local memory = dictionary or {lang_name="test", dict_lookup=function() end, iter_dict=stream({})}
  local aliases = { dict_lookup=function() end, iter_dict=stream(exact) }
  local properties = {}
  local env = {
    engine={context={get_option=function() return false end,
      set_property=function(_,name,value) properties[name]=value end}},
    native={lang_name="test", user_dict=user, query=function() return {iter=stream(candidates)} end},
    joint=search, fixed_first=fixed or {}, memory=memory, aliases=aliases,
    query_count=0, user_lookup_count=0,
    lexical_score=function(_,weight) return weight end, transition_score=function() return 0 end,
  }
  local next_item = policy.rank(code,{start=start,_end=start+#code},env,nodes,
                                function() return {} end,false)
  local output,seen = {},{}
  for i=1,1000 do
    local item, origin = next_item()
    if not item then return output,properties end
    check(not seen[item.text], "one visible surface")
    check(item.start==start and item._end>start and item._end<=start+#code, "raw key range")
    check(origin=="exact" or origin=="learned" or origin=="lattice" or origin=="lexical", "missing origin")
    seen[item.text]=true
    output[i]=item
  end
  error("unbounded menu")
end
do
  local choices = {{text="老是"}, {text="老师"}, {text="老实"}}
  local function isolated(start, candidates, fixed)
    return rank("lcui", {}, choices, candidates or {}, fixed, nil, nil, start)
  end
  local head = isolated(0)
  check(head[1].text=="老师" and head[2].text=="老是" and head[3].text=="老实",
        "only the default standalone spelling changes order")
  check(isolated(7)[1].text=="老是", "preserve a remaining segment")
  check(isolated(0, {}, {lcui="老是"})[1].text=="老是", "fixed shortcuts take precedence")
  local learned = {text="老是", start=0, _end=4, type="user_table"}
  check(isolated(0, {learned})[1]==learned, "keep the learned native candidate")
end
local echoed = proposal("你好", 4, "table", -1e8)
local rival = proposal("拟好", 4, "table", 1e8)
local complete = {node("nihc","你好",-20),node("nihc","拟好",-2000)}
local describe, expanded = search.describe, 0
search.describe = function(...)
  expanded = expanded + 1
  return describe(...)
end
local out = rank("nihc",complete,{}, {rival,echoed,echoed,proposal("你好",2)})
check(out[1]==echoed and out[2]==rival and #out==2, "joint ordering keeps genuine objects")
check(expanded==0, "genuine objects do not need a second materialization")
local function chain()
  local first = node("ni","你",-200)
  first.edge.codes, first.edge.native_key = {21,22}, "ni rx "
  local last = node("hc","好",-500)
  last.previous, last.count, last.surface, last.finish = first, 2, "你好", 4
  last.edge.codes, last.edge.native_key = {23}, "hao "
  return last
end
do
  local queries = {}
  local dictionary = {
    lookup_words=function(_, code, prediction, bound)
      queries[#queries+1] = code
      assert(prediction and bound==1)
      return {iter=stream({})}
    end
  }
  local n = chain()
  local learned = rank("nihc",{n},{},{echoed},nil,dictionary)
  check(#queries==1 and queries[1]=="ni rx hao \t你好", "preserve multi-code key and text")
  check(learned[1]==echoed and expanded==0, "personalize without rebuilding a phrase")
  local built = rank("nihc",{n},{},{},nil,dictionary)
  check(expanded==1 and built[1].preedit=="ni hc", "expand the visible lattice path once")
  check(n.user==nil and #queries==2, "reread user state without mutating shared evidence")
end
search.describe = describe
out = rank("nihc",complete,{}, {proposal("你好",2),proposal("假",5)})
check(out[1].text=="你好" and out[1]._end==11 and #out==2, "partial cannot replace a complete surface")
local partial = node("ni","你",-1)
out = rank("nihc",{partial,node("nihc","你好",-50000)}, {}, {})
check(out[2].text=="你" and out[2]._end==9 and out[2].comment=="待续:hc","pending span and raw remainder")
out = rank("ni", {node("ni","泥",99999)}, {{text="你"},{text="泥"}}, {}, {ni="你"})
check(out[1].text=="你","protected rank survives a lexical rival")
local exact = {}
for i=1,147 do exact[i]={text="字"..i} end
out = rank("ni", {}, exact, {})
check(#out==147 and out[147].text=="字147", "exact table survives the lexical shortlist")
for _,case in ipairs({{"gvyt","鲑","规约"},{"abcd","字","词语"}}) do
  local code, glyph, word = table.unpack(case)
  local learned = proposal(glyph,4,"user_table",1e8)
  out = rank(code, {node(code,glyph,-22000),node(code,word,-22100)}, {{text=glyph}}, {learned})
  check(out[1].text==word and out[2]==learned,"direct word/glyph policy is spelling independent")
  out = rank(code, {node(code,glyph,-21322),node(code,word,-22197)}, {{text=glyph}}, {})
  check(out[1].text==glyph,"a stronger shaped character wins beyond the half-bit prior")
  out = rank(code, {node(code,glyph,-10000),node(code,word,-22100)}, {{text=glyph}}, {})
  check(out[1].text==glyph,"stronger character evidence wins")
end
-- The first matching prefix wins. A cache must never turn a later whole
-- word into the first match or consult row 65. Reopening the decision
-- also has to discard the snapshot.
do
  local rows, lookups = {{text="甲",weight=-100},{text="甲乙",weight=500}}, 0
  for i=3,63 do rows[i] = {text="字"..i,weight=1} end
  rows[64], rows[65] = {text="乙",weight=-20}, {text="丙",weight=999}
  local dictionary = {
    dict_lookup=function(_,key,prediction,limit)
      check(key=="ni" and not prediction and limit==64,"fixed lexical bound")
      lookups = lookups+1
    end,
    iter_dict=stream(rows)
  }
  local candidates = {}
  for i,text in ipairs({"甲乙","甲","乙","丙"}) do
    candidates[i] = proposal(text,2)
    candidates[i].preedit = "ni"
  end
  local function query() return rank("ni",{},{},candidates,nil,nil,dictionary) end
  local result = query()
  check(lookups==1 and result[1].text=="乙" and result[2].text=="甲", "ordered lookup once per token")
  rows[1].weight = 20
  check(query()[1].text=="甲" and lookups==2,"fresh bucket after decision")
end
local failed = {lookup_words=function() error("storage failure") end}
local result, properties = rank("nihc",{complete[1],partial},{},{},nil,failed)
check(properties.xhup_flow_learning_status=="storage_read_failed","storage failure visible")
check(result[1].text=="你好" and result[2].text=="你","storage failure preserves both spans")
print(string.format("PASS joint policy: %d assertions", checks))
