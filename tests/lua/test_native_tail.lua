dofile("tests/lua/runtime_path.lua")
local policy = require("xhup_flow.native_tail")
local checks = 0
local function check(ok, why) assert(ok, why); checks = checks + 1 end
local function stream(items)
  return { iter = function() local i=0; return function() i=i+1; return items[i] end end }
end
Segment = function(start, finish) return { start=start, _end=finish } end
ShadowCandidate = function() error("a second shadow would break native learning") end
local function fixture(input, start)
  local env = { engine = { schema = {config={get_bool=function() return false end}} } }
  local base, created, calls, emitted = {}, {}, {}, {}
  for i=1,100 do base[i]={ text=tostring(i), start=start, _end=start+#input, quality=10 } end
  local current, visits, lookups = "", 0, 0
  local exact = { ni=true, hc=true, hcn=true, hcnz=true, nihc=true, qu=true }
  local memory = {
    dict_lookup = function(_, code, predict, bound)
      check(predict==false and bound==1, "exact bounded lookup")
      current=code; lookups=lookups+1
      return false -- old bool API must not be treated as existence
    end,
    iter_dict = function()
      local i=0
      return function()
        if (exact[current] or env.dense) and i<20 then
          i=i+1; visits=visits+1
          return {text="native edge", weight=-4.2} -- weight is intentionally irrelevant
        end
      end
    end,
  }
  local native = { query = function(_, query, segment)
    calls[#calls+1] = query
    if #calls==1 then return stream(base) end
    local items={}
    for i=1,10 do
      local candidate={ text="native:"..query, start=segment.start,
        _end=segment._end-(env.partial and 1 or 0), type="sentence", quality=10, preedit=query, comment="" }
      items[i]=candidate; created[candidate]=true
    end
    return stream(items)
  end }
  Component = { TableTranslator = function(engine, _, name)
    check(engine==env.engine and name=="table_translator@flow_readonly", "learning-off constructs no writer")
    return native
  end }
  Component.Translator = Component.TableTranslator
  Memory = function(engine, schema, name)
    check(engine==env.engine and schema==engine.schema and name=="flow_lookup", "read-only namespace")
    return memory
  end
  yield=function(candidate) emitted[#emitted+1]=candidate end
  policy.init(env)
  return env, base, created, calls, emitted, function() return visits,lookups end
end
local function run(input, start, configure)
  local env,base,created,calls,output,counts=fixture(input,start)
  if configure then configure(env) end
  policy.func(input,{start=start,_end=start+#input,tags={}},env)
  return env,base,created,calls,output,counts
end

local env,base,created,calls,output,counts=run("nihcnzqu",10)
check(#calls<=5 and calls[2]=="ni hcnz qu","structural path is native exact-boundary query")
for i=1,policy.HEAD do check(output[i]==base[i],"native visible prefix is not displaced by structural alternatives") end
local alternative=output[policy.HEAD+1]
check(alternative.type=="sentence" and alternative._end==18,"native type and raw outer endpoint")
check(created[alternative],"genuine native object preserved, never another shadow")
check(alternative.quality==10,"native quality unchanged, no structural score boost")
local found={}
for _,c in ipairs(output) do found[c]=(found[c] or 0)+1 end
for i,c in ipairs(base) do
  check(found[c]==1,"every base object retained exactly once")
  if i>policy.HEAD then check(output[#output-#base+i]==c,"entire base tail unchanged") end
end
-- Independent of score magnitudes/types/spans: the provider cannot overtake
-- the native protected prefix. All original identities and order survive.
for size=0,12 do
  local e,b,_,_,out=fixture("nihcnzqu",0)
  for i=#b,size+1,-1 do b[i]=nil end
  for i,c in ipairs(b) do c.quality=-1000*i; c.type="completion"; c._end=i%3 end
  policy.func("nihcnzqu",{start=0,_end=8,tags={}},e)
  for i=1,math.min(size,policy.HEAD) do check(out[i]==b[i],"protected prefix ignores invented structural preference") end
  local originals={};for _,c in ipairs(out) do if c.type=="completion" then originals[#originals+1]=c end end
  check(#originals==size,"empty/short/base stream has no losses")
  for i,c in ipairs(b) do check(originals[i]==c,"entire native relative order preserved") end
end
-- The opt-out from the full beam can still respect an exact shape constraint.
-- A native requery may remove a spurious character, never invent or substitute.
local function repair_case(base_type, base_text, proposal, attested, index, end_delta)
  local e,b,_,_,out=fixture("nihcnzqu",10)
  b[1].type,b[1].text,b[1]._end=base_type,base_text,18+(end_delta or 0)
  e.edge_lengths=index and { ni="\2\4", hc="\2\3\4", nz="\2", qu="\2" } or nil
  local current, probes, inspections = nil, 0, 0
  e.memory.dict_lookup=function(_,code,predict,limit)
    check(not predict and (limit==1 or limit==8),"repair dictionary uses exact lookup")
    if limit==8 then
      check(code=="hcnz","only four-key constraints are revalidated")
      probes=probes+1
    end
    current=limit
  end
  e.memory.iter_dict=function()
    local i=0
    return function()
      i=i+1
      if current==1 then return i==1 and {text="edge"} or nil end
      if i>20 then return nil end
      inspections=inspections+1
      return {text=(attested and i==3) and "好" or "号"}
    end
  end
  local repaired
  local queries=0
  e.native.query=function(_,q,seg)
    queries=queries+1
    if queries==1 then return stream(b) end
    if q~="ni hcnz qu" then return stream({}) end
    repaired={text=proposal,start=seg.start,_end=seg._end,type="sentence",quality=-50}
    return stream({repaired})
  end
  policy.func("nihcnzqu",{start=10,_end=18,tags={}},e)
  return out,b,repaired,queries,probes,inspections
end
local shape_out, shape_base, shape, shape_calls, shape_probes, shape_visits =
  repair_case("sentence","你好耨去","你好去",true,true)
check(shape_out[1]==shape and shape_out[2]==shape_base[1],"exact shape restores the first choice without removing native choice")
check(shape._end==18 and shape.quality==-50,"repair preserves native identity, raw span and quality")
check(shape_calls<=5 and shape_probes==1 and shape_visits==3,"no extra translation, bounded exact verification")
local shape_instances=0
for _,item in ipairs(shape_out) do if item==shape then shape_instances=shape_instances+1 end end
check(shape_instances==1,"promoted native object is not emitted twice")
for _,c in ipairs({
  {"table","你好耨去","你好去",true,true},
  {"user_table","你好耨去","你好去",true,true},
  {"sentence","你好耨去","你号去",true,true},
  {"sentence","你好耨去","你好去",false,true},
  {"sentence","你好耨去","你好去",true,false},
  {"sentence","你好耨去","你好去",true,true,-1},
}) do
  local o,b,_,_,_,v=repair_case(table.unpack(c))
  check(o[1]==b[1],"exact, partial, unverified and substitution candidates retain native first choice")
  check(v<=8,"lookup row cap with unsupported iterator behavior")
end

local visits,lookups=counts()
check(visits<=lookups and lookups<=#("nihcnzqu")*31,"single edge per exact lookup")

for _,input in ipairs({"","ni","ni'hc","ni2",string.rep("n",129)}) do
  local e,b,_,q,o,c=run(input,0)
  check(#q==1 and c()==0,"unsupported input bypasses planning")
  check(#o==#b and o[1]==b[1],"untouched native fallback")
end
local e,b,_,q,o=run("nihc",0)
check(o[1]==b[1],"standalone fixed codes not structurally promoted")
for _,c in ipairs(o) do if created[c] then check(c._end<4,"no full plan on 2/3/4 keys") end end
local dense=string.rep("n",128)
e,b,_,q,o,counts=run(dense,0,function(v) v.dense=true end)
visits,lookups=counts()
check(lookups<=128*31 and visits<=lookups,"worst-case lookup/iteration budget")
check(#q<=5 and #o<=#b+8,"native query and candidate budgets")

e,b,_,q,o=run("nihcnzqu",0,function(v) v.partial=true end)
check(#o==#b,"incomplete native query results never masquerade as full coverage")
e,b,_,q,o=run("nihcnzqu",0,function(v)
  v.memory.dict_lookup=function() error("injected lookup failure") end
end)
check(e.native_error=="boundary lookup failed" and #o==#b,"lookup failure preserves base")
e,b,_,q,o=run("nihcnzqu",0,function(v)
  v.native.query=function() error("injected provider failure") end
end)
check(e.native_error=="native query failed" and #o==0,"provider error contained")
Component=nil; policy.init(e)
check(not e.native and e.native_error=="native translator API unavailable","missing API explicit")
policy.fini(e); check(not e.native and not e.memory,"native resources released")
-- Budget enforcement happens inside the one native memorization callback.
local function learning_fixture(tick, limit, history)
  local native = { user_dict={tick=tick}, writes=0,
    memorize=function(self, entry) self.writes=self.writes+1; self.user_dict.tick=self.user_dict.tick+#entry:get(); return true end,
    disconnect=function(self) self.user_dict=nil end }
  local status
  local engine={ context={set_property=function(_,name,value) check(name=="xhup_flow_learning_status","status property"); status=value end},
    schema={config={get_bool=function(_,name)
      if name=="flow/encode_commit_history" then
        if history=="missing" then return nil end
        return history==true
      end
      return name~="flow_readonly/enable_user_dict" and name~="flow_lookup/enable_user_dict"
    end, get_int=function(_,name)
      if name=="flow/learning_max_updates" then return limit end
      if name=="flow/max_phrase_length" then return 20 end
      if name=="flow/max_homographs" then return 1 end
    end}}}
  local constructor=function(_,_,name)
    if name=="table_translator@flow_readonly" then
      return {memorize=function() error("readonly cannot learn") end, disconnect=function() end}
    end
    check(name=="table_translator@flow","one writer after readonly capability probe")
    return native
  end
  Component={Translator=constructor, TableTranslator=constructor}
  Memory=function() return {} end
  local e={engine=engine};policy.init(e)
  return e,native,function() return status end
end
local function learned_element(text, count, custom)
  local printed = count > 0 and (string.rep("1,", count - 1) .. "1") or ""
  return {text=text, custom_code=custom or "", code={print=function() return printed end}}
end
local entry={get=function() return {
  learned_element("你",1),learned_element("好",1),learned_element("去",1)} end}
local le,native,status=learning_fixture(0,35)
check(native.memorize_callback(native,entry) and native.writes==1,"one allowed native update")
check(not native.memorize_callback(native,entry) and native.writes==1,"quota refuses before native writes")
for _, history in ipairs({true, "missing"}) do
  local guarded, writer, guarded_status = learning_fixture(0,65536,history)
  check(guarded.native~=writer and writer.user_dict==nil and writer.writes==0,
    "unbudgeted history writer is disconnected before any commit")
  check(guarded_status()=="bounded_api_unavailable", "unverified history policy is visible")
end
check(status()=="quota_exhausted","quota refusal visible")
le,native,status=learning_fixture(1000000000,65536)
check(not native.memorize_callback(native,entry) and native.writes==0,"oversize imported tick fails closed")
le,native,status=learning_fixture(0,65536)
local huge={get=function() return {{text=string.rep("x",257)}} end}
check(not native.memorize_callback(native,huge) and native.writes==0,"unbounded text never learned")
local corrupt={get=function() error("unverified commit") end}
check(not native.memorize_callback(native,corrupt) and status()=="storage_unverified","callback errors cannot bypass bounds")
policy.fini(le);check(native.memorize_callback==nil,"callback cycle released on fini")
-- One atomic Phrase must not bypass the old multi-element storage budget.
le,native,status=learning_fixture(0,65536)
local bounded={get=function() return {learned_element("你好",64)} end}
check(native.memorize_callback(native,bounded) and native.writes==1,"64 canonical units can learn")
local oversized={get=function() return {learned_element("你好",65)} end}
check(not native.memorize_callback(native,oversized) and native.writes==1
  and status()=="commit_limit","atomic Phrase cannot hide 65 canonical units")
local combined={get=function() return {learned_element("你",33),learned_element("好",32)} end}
check(not native.memorize_callback(native,combined) and native.writes==1,
  "canonical unit budget is shared across elements")
local text_total={get=function() return {
  learned_element(string.rep("a",129),1),learned_element(string.rep("b",129),1)} end}
check(not native.memorize_callback(native,text_total) and native.writes==1,
  "text byte budget is shared across elements")
local custom_huge={get=function() return {learned_element("你",0,string.rep("n",4097))} end}
check(not native.memorize_callback(native,custom_huge) and native.writes==1,
  "custom codes cannot bypass the byte budget")
local custom_valid={get=function() return {learned_element("你好",0,"ni hc ")} end}
check(native.memorize_callback(native,custom_valid) and native.writes==2,
  "native custom-code entries retain bounded learning")
local empty_code={get=function() return {learned_element("你好",0)} end}
check(not native.memorize_callback(native,empty_code) and native.writes==2,
  "unaddressable entries never enter the user dictionary")
policy.fini(le)
-- Old Lua must never even construct the learning-enabled namespace.
local legacy_calls = {}
Component = {Translator=function(_, _, name)
  legacy_calls[#legacy_calls+1]=name
  check(name=="table_translator@flow_readonly","old binding never constructs a writer")
  return {query=function() return stream({}) end}
end}
local legacy={engine={schema={config={get_bool=function(_, key)
  if key=="flow_readonly/enable_user_dict" then return false end
  return true
end}}}}
policy.init(legacy)
check(#legacy_calls==1 and legacy.native and legacy.learning_status=="bounded_api_unavailable",
  "old API degrades visibly while retaining native typing")
policy.fini(legacy)
-- A custom lookup namespace must never open a user dictionary implicitly.
local memory_calls = 0
Memory = function() memory_calls = memory_calls + 1; return {} end
for _, flag in ipairs({true, "missing"}) do
  legacy.engine.schema.config.get_bool = function(_, key)
    if key == "flow_readonly/enable_user_dict" then return false end
    if key == "flow_lookup/enable_user_dict" then
      if flag == "missing" then return nil end
      return flag
    end
    return true
  end
  policy.init(legacy)
  check(memory_calls == 0 and legacy.memory == nil and legacy.native ~= nil,
    "unverified lookup cannot open storage; read-only native typing survives")
  policy.fini(legacy)
end
legacy.engine.schema.config.get_bool=function() return nil end
policy.init(legacy)
check(#legacy_calls==3 and not legacy.native and legacy.learning_status=="readonly_config_unverified",
  "missing readonly flag fails before constructing any provider")
legacy.engine.schema.config.get_bool=function() return true end
policy.init(legacy)
check(#legacy_calls==3 and not legacy.native,"customized writable fallback rejected")
local legacy_tick,old_writer,old_status=learning_fixture(nil,65536)
check(legacy_tick.native~=old_writer and old_status()=="bounded_api_unavailable",
  "backported TableTranslator without tick disconnects writer and keeps readonly typing")
check(old_writer.user_dict==nil and old_writer.writes==0,"unsupported tick cannot write")
local corrupt_tick,bad_writer,bad_status=learning_fixture(math.huge,65536)
check(corrupt_tick.native~=bad_writer and bad_status()=="storage_unverified","infinite tick fails closed")
local unavailable,writer,storage_status=learning_fixture(0,65536)
writer.user_dict=nil
policy.init(unavailable)
check(storage_status()=="storage_unavailable","missing storage is not learning-off evidence")
print(string.format("PASS native boundary policy: %d assertions (Lua stubs, not librime)",checks))
