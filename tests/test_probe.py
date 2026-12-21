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
Key={F3=3,F4=4,F5=5,F6=6,F8=8,F7=7,F9=9,F10=10,F11=11,F12=12}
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
assert(#queue==1,"rescue loop scheduled at load")
local loopFn=table.remove(queue,1)
assert(keys[3] and keys[8],"Shift+F3 and Shift+F8 bound")
for _,k in ipairs({4,5,6,7,9,10,11,12}) do assert(not keys[k],"debug key "..k.." removed") end
-- Flee planning projects both ends, reads only the array length, and refuses bad paths.
local a,p=obj(0),obj(-100)
p.IsA=function()return true end
assert(#plan(a,p)==2 and reads==2)
count=1000000;assert(plan(a,p)==nil and reads==2)
count=0;assert(plan(a,p)==nil and reads==2)
count=2;onMesh=false;assert(plan(a,p)==nil and reads==2);onMesh=true
-- givePickup targets the nearest unowned weapon only and hands it to the native activity.
local function weapon(name,x,owner)
 return {IsValid=function()return true end,IsActorBeingDestroyed=function()return false end,
  GetOwner=function()return owner end,K2_GetActorLocation=function()return {X=x,Y=0,Z=0} end,
  GetFName=function()return {ToString=function()return name end} end}
end
local given
local act={IsValid=function()return true end,GetFName=function()return {ToString=function()return "act" end} end,
 SetLocation=function()end,SearchRadius=500}
local mgr={IsValid=function()return true end,CreateActivity=function()return act end,
 GiveActivityTo=function(_,x,who) given=x return true end}
FindFirstOf=function()return mgr end
FText=function(s)return s end
FindAllOf=function(c) if c=="BaseWeapon" then return {weapon("held",10,p),weapon("far",900,nil),weapon("near",300,nil)} end return {} end
a.GetController=function()return {} end
local gun=givePickup(a,1200)
assert(gun and gun:GetFName():ToString()=="near" and given==act and act.PickupItem==gun and act.SearchRadius>=500)
FindAllOf=function() return {weapon("held",10,p)} end
assert(givePickup(a,1200)==nil)
-- rebind: same controller re-possesses only when the combat activity is missing and the suspect is idle.
local function no() return false end
local function yes() return true end
local controller=obj(0)
controller.IsActorBeingDestroyed=no
local s=obj(50)
s.IsActiveForMovement=yes
s.bPickingUpWeapon=false
local owner=controller
s.GetController=function()return owner end
local binds=0
controller.UnPossess=function() owner=nil end
controller.Possess=function(self,target)
 assert(target==s);owner=self;binds=binds+1;self.CombatActivity=weapon("fresh",0,nil)
end
controller.CombatActivity=weapon("Combat_1",0,nil)
assert(rebind(s)=="already active")
controller.CombatActivity=weapon("None",0,nil)
assert(not namedObject(controller.CombatActivity))
s.bPickingUpWeapon=true
assert(rebind(s)=="busy")
s.bPickingUpWeapon=false
s.IsSurrendered=yes
assert(rebind(s)=="busy")
s.IsSurrendered=no
assert(binds==0 and rebind(s)=="restored" and binds==1)
assert(rebind(s)=="already active" and binds==1)
-- Ally rescue selection, interruption, hold timer and toggles.
assert(rescue.on)
local function actor(name,x)
 local a=weapon(name,x,nil)
 a.GetController=function()return controller end
 for _,method in ipairs({"IsBeingArrested","IsArrestedAndDead","IsArrestedAndIncapacitated","IsExitingSurrender","IsPlayingDead","IsTakingHostage","IsPlayingStunAnimation","IsArrested","IsSurrendered","GetEquippedItem","GetAttachParentActor"}) do a[method]=no end
 a.IsA=yes;a.IsSameFaction=yes;a.HasLineOfSightToCharacter=yes;a.IsActiveForMovement=yes
 return a
end
local helper,captive,player=actor("helper",100),actor("prisoner",0),actor("player",2500)
controller.CurrentActivity=nil
captive.IsArrested=yes;captive.IsSurrendered=yes;captive.bArrestComplete=true
hostPawn=function()return player end
rescue.pawn="player"
current=nil
local rescues=0
release=function(target,h,pawn) assert(target==captive and h==helper);rescues=rescues+1 end
FindAllOf=function(name) if name=="SuspectCharacter" then return {helper,captive} end if name=="PlayerCharacter" and player:IsA() then return {player} end return {} end
helper.HasLineOfSightToCharacter=no;rescue.hear=0;rescueTick();assert(not rescue.job,"unseen beyond hearing range");rescue.hear=1500
helper.HasLineOfSightToCharacter=yes;helper.IsSameFaction=no;rescueTick();assert(rescue.job,"faction is not enforced");rescue.job=nil;rescue.cool={}
helper.IsSameFaction=yes
rescueTick();assert(rescue.job and rescue.job.held==1 and controller.bStopDecisionMaking==true)
helper.IsSurrendered=yes;rescueTick();assert(not rescue.job and rescues==0 and controller.bStopDecisionMaking==false)
helper.IsSurrendered=no;rescue.cool={}
player=actor("player",50);rescueTick();assert(not rescue.job,"visible officer blocks")
player=actor("player",2500)
for i=1,rescue.hold do rescueTick() end
assert(rescues==0)
rescueTick();assert(rescues==1 and not rescue.job)
rescueTick();assert(rescues==1,"pair cooldown")
keys[3]();assert(not rescue.on)
keys[3]();assert(rescue.on)
rescue.cool={}
helper=actor("far helper",650)
local moves=0
controller.MoveToLocation=function(_,dest) assert(dest.X==0);moves=moves+1;return 2 end
controller.GetMoveStatus=function()return 3 end
rescueTick();assert(moves==1 and rescue.job and rescue.job.held==0 and controller.bStopDecisionMaking==true,"paused while walking")
rescueTick();assert(moves==1 and rescues==1)
helper.HasLineOfSightToCharacter=no
rescueTick();assert(rescue.job,"sight loss while walking is tolerated")
helper.IsSurrendered=yes;rescueTick();assert(not rescue.job and controller.bStopDecisionMaking==false,"walk pause restored");helper.IsSurrendered=no
keys[3]();assert(not rescue.on)
player=actor("next map",2000)
helper=actor("new helper",80)
rescueTick();assert(rescue.on and rescue.job and rescue.job.held==1,"new player re-enables rescue")
player=actor("spectator",15);player.IsA=no
for i=1,rescue.hold do rescueTick() end
assert(rescues==2 and rescue.on and not rescue.job,"spectator camera is not a witness")
queue={};loopFn();assert(#queue==1,"loop reschedules itself")
""")
print("PASS: flee path projection and bounds, nearest unowned weapon, same-controller rebind, ally selection, witnesses, hold timer, cooldown, toggles, loop")