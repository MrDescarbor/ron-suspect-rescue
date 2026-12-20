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
Key={F4=4,F5=5,F8=8,F7=7}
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
function nav:FindPathToLocationSynchronously(a,start,dest)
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
local a,p=obj(0),obj(-100)
assert(#plan(a,p)==2 and reads==2)
count=1000000;assert(plan(a,p)==nil and reads==2)
count=0;assert(plan(a,p)==nil and reads==2)
attempts=0;released={actor="target",target=a,pawn=p,weapons={}}
keys[4]();drain();assert(attempts==4)
keys[4]();drain();assert(attempts==8)
""")
print("PASS: bounded vector reads, zero and excessive lengths, limited retries, repeat F4")
