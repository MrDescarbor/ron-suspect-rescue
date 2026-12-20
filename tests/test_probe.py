"""Run from the repository root with Python and lupa installed."""
from pathlib import Path

from lupa.lua54 import LuaRuntime
src=Path("RescueProbe/Scripts/main.lua").read_text()
lua=LuaRuntime()
lua.execute("""
print=function() end
local nav={IsValid=function()return true end,ForEachName=function()end,IsStandalone=function()return true end}
function StaticFindObject() return nav end
function RegisterHook()end
Key={F4=4,F5=5,F6=6,F8=8,F7=7,F9=9,F10=10,F11=11}
ModifierKey={SHIFT=1}
keys={}
function RegisterKeyBind(k,m,f)keys[k]=f end
function ExecuteInGameThread(f) f() end
queue={}
function ExecuteWithDelay(ms,f) table.insert(queue,f) end
function drain()
 for i=1,20 do if #queue==0 then return end;table.remove(queue,1)() end
 error("unexpected callback chain")
end
reads=0
count=2
onMesh=true
function nav:K2_ProjectPointToNavigation(a,v,out)
 if not onMesh then return false end
 out.X=v.X;out.Y=v.Y;out.Z=-88;return true
end
function nav:FindPathToLocationSynchronously(a,start,dest)
 assert(start.Z==-88 or start.Z==0,"unexpected start height")
 if start.Z~=-88 or dest.Z~=-88 then return {IsValid=function()return true end,PathPoints={}} end
 local arr=setmetatable({}, {__len=function() return count end,__index=function(_,i)
 reads=reads+1;assert(reads<40,"overread");return i==1 and start or dest end})
 return {IsValid=function()return true end,PathPoints=arr}
end
function nav:K2_GetRandomReachablePointInRadius()return false end
function obj(x)
 return {IsValid=function()return true end,K2_GetActorLocation=function()return {X=x,Y=0,Z=0} end,
 GetFName=function()return {ToString=function()return "target" end} end,HasAuthority=function()return true end,
 IsSurrendered=function()return false end, IsArrested=function()return false end,
 IsBeingArrested=function()return false end,GetEquippedWeapon=function()return nil end,
 IsExitingSurrender=function()return false end,Surrender=function() attempts=attempts+1 end}
end
"""+src+"""
assert(#queue==1,"pickup watcher scheduled at load")
local watcher=table.remove(queue,1)
local a,p=obj(0),obj(-100)
assert(#plan(a,p)==2 and reads==2)
count=1000000;assert(plan(a,p)==nil and reads==2)
count=0;assert(plan(a,p)==nil and reads==2)
count=2;onMesh=false;assert(plan(a,p)==nil and reads==2);onMesh=true
attempts=0;released={actor="target",target=a,pawn=p,weapons={}}
keys[4]();drain();assert(attempts==4)
keys[4]();drain();assert(attempts==8)
assert(keys[6],"Shift+F6 native free bound")
assert(keys[9],"Shift+F9 dump bound")
assert(keys[10] and keys[11],"Shift+F10 and Shift+F11 bound")
-- Pickup watcher logs one START and one END per pickup and keeps polling.
logs={}
print=function(s) table.insert(logs,s) end
local s=obj(50)
s.bPickingUpWeapon=false
s.GetController=function() return nil end
s.GetEquippedItem=function() return nil end
FindAllOf=function(c) if c=="SuspectCharacter" then return {s} end return {} end
local function count(word) local n=0 for _,l in ipairs(logs) do if l:find(word,1,true) then n=n+1 end end return n end
queue={}
watcher();assert(#queue==1)
s.bPickingUpWeapon=true
table.remove(queue,1)();table.remove(queue,1)()
assert(count("PICKUP START")==1 and #queue==1)
s.bPickingUpWeapon=false
table.remove(queue,1)()
assert(count("PICKUP END")==1 and #queue==1)
""")
print("PASS: projected path endpoints, off-navmesh refusal, bounded vector reads, zero and excessive lengths, limited retries, repeat F4, pickup watcher")
