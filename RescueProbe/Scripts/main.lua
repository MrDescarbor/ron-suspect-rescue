local function log(s) print("[RescueProbe] "..tostring(s).."\n") end
local function valid(a) return a and a:IsValid() end
local function dist(a,b)
 local x,y=a:K2_GetActorLocation(),b:K2_GetActorLocation()
 return math.sqrt((x.X-y.X)^2+(x.Y-y.Y)^2+(x.Z-y.Z)^2)
end
local function snapshot(a,t)
 if not valid(a) then return log("target gone") end
 local w=a:GetEquippedWeapon()
 local d,gun=2500,nil
 for _,g in ipairs(FindAllOf("PickupWeaponActor") or {}) do
 if valid(g) then
 local r=dist(a,g)
 if r<d then gun,d=g,r end
 end
 end
 log(("%ds arrested=%s surrendered=%s equipped=%s nearestPickup=%s"):format(t,tostring(a:IsArrested()),tostring(a:IsSurrendered()),valid(w) and w:GetFullName() or "none",gun and (gun:GetFullName().." cm="..math.floor(d)) or "none"))
end
local tracked,untilTime
local hooked,reason=pcall(function()
 RegisterHook("/Script/ReadyOrNot.ReadyOrNotCharacter:OnEquippedWeaponFire",function(context)
 if tracked and os.time()<=untilTime and context:get():GetAddress()==tracked then
 log("target fired")
 tracked=nil
 end
 end)
end)
log("fire hook "..tostring(hooked).." "..tostring(reason))
local function run()
 local pc
 for _,p in ipairs(FindAllOf("PlayerController") or {}) do
 if p:IsLocalPlayerController() then pc=p end
 end
 if not valid(pc) then return log("no player") end
 local pawn=pc:K2_GetPawn()
 if not valid(pawn) or not pawn:HasAuthority() then return log("no authority") end
 local target,d=nil,300
 for _,a in ipairs(FindAllOf("SuspectCharacter") or {}) do
 if valid(a) and a:IsArrested() and not a:IsArrestedAndDead() and not a:IsArrestedAndIncapacitated() then
 local r=dist(a,pawn)
 if r<d then target,d=a,r end
 end
 end
 if not target then return log("no conscious arrested suspect within 3m") end
 log(target:GetFullName())
 if not pawn:IsA("/Script/ReadyOrNot.PlayerCharacter") then return log("wrong pawn") end
 local gs=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
  if valid(StaticFindObject("/Script/Engine.KismetSystemLibrary:IsStandalone")) then
 if not gs:IsStandalone(pawn) then return log("offline only") end
 else
 local state=StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetGameState(pc)
 if not valid(state) or #state.PlayerArray~=1 then return log("requires one player") end
 end
 snapshot(target,0)
 local held=target.bArrestComplete
 if held~=true or target.bArrestedAsRagdoll or target:IsBeingArrested() then return log("unsupported arrest state") end
 tracked,untilTime=target:GetAddress(),os.time()+30
 target.bArrestComplete=false
 if target:IsArrested() then
 target.bArrestComplete=true
 return log("still arrested; flag restored")
 end
 log("IsArrested cleared; checking surrender")
 if target:IsSurrendered() and target:CanExitSurrender() then
 local mode=target:DetermineSurrenderExitType()
 log("exit mode="..tostring(mode))
 log("exit result="..tostring(target:SurrenderExit(mode,pawn:K2_GetActorLocation())))
 end

 for _,t in ipairs({1,4,8,15,25}) do
 ExecuteWithDelay(t*1000,function()
 ExecuteInGameThread(function()
 local success,msg=pcall(snapshot,target,t)
 if not success then log(msg) end
 end)
 end)
 end
end
RegisterKeyBind(Key.F8,{ModifierKey.SHIFT},function()
 ExecuteInGameThread(function()
 local success,msg=pcall(run)
 if not success then log(msg) end
 end)
end)
for _,path in ipairs({"/Script/Engine.KismetSystemLibrary:IsStandalone","/Script/Engine.Actor:HasAuthority","/Script/Engine.Controller:IsLocalPlayerController"}) do
 log(path.." "..tostring(valid(StaticFindObject(path))))
end
log("Shift+F8 flag test ready")





