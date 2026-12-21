-- Single-player unarmed release and re-arrest diagnostics.
local function log(s) print("[RescueProbe] "..tostring(s).."\n") end
local function valid(a) return a and a:IsValid() end
local function safe(fn)
    local ok, result = pcall(fn)
    if not ok then log("error: "..tostring(result)) end
    return ok and result
end
-- Run fn on the game thread after ms. Scheduling from the async thread raced the Lua registry
-- ("Ref was not function") and killed the watcher, so prefer the game-thread timer when present.
local function later(ms,fn)
    if ExecuteInGameThreadWithDelay and pcall(ExecuteInGameThreadWithDelay,ms,function() safe(fn) end) then
        return
    else
        ExecuteWithDelay(ms,function() ExecuteInGameThread(function() safe(fn) end) end)
    end
end
local function id(a)
    return valid(a) and a:GetFName():ToString() or "-"
end
local function distance(a,b)
    local x,y = a:K2_GetActorLocation(), b:K2_GetActorLocation()
    return math.sqrt((x.X-y.X)^2+(x.Y-y.Y)^2+(x.Z-y.Z)^2)
end

local enums = {}
-- Whether each suspect's controller currently holds a combat activity; the watcher logs changes.
local combatState = {}
-- Store scalar observations only. A destroyed activity can pass IsValid().
local function namedObject(obj)
    local name=id(obj)
    return name~="-" and name~="None" and name~=""
end
local function phase(a,where)
    local c=a:GetController()
    if not valid(c) then return end
    local key=id(a)
    local obj=c.CombatActivity
    local has=namedObject(obj)
    local state=("controller=%s combat=%s surrender=%s complete=%s binding=%s arrested=%s exit=%s fake=%s weapon=%s"):format(
        id(c),id(obj),tostring(a:IsSurrendered()),tostring(a:IsSurrenderComplete()),
        tostring(a:IsBeingArrested()),tostring(a:IsArrested()),tostring(a:IsExitingSurrender()),
        tostring(a.bIsFakeSurrender),id(a:GetEquippedWeapon()))
    local old=combatState[key]
    if where~="poll" or not old or old.state~=state then
        local event=old and old.has~=has and (has and "GAINED" or "LOST") or "STATE"
        log("COMBAT "..event.." "..key.." "..where.." "..state)
        combatState[key]={has=has,state=state}
    end
end
local function phaseHook(class,method)
    local function report(ctx,side)
        safe(function()
            local a=ctx:get()
            if valid(a) and a:IsA("/Script/ReadyOrNot.SuspectCharacter") then phase(a,side..method) end
        end)
    end
    safe(function()
        RegisterHook("/Script/ReadyOrNot."..class..":"..method,
            function(ctx) report(ctx,"before:") end,function(ctx) report(ctx,"after:") end)
        log("phase hook "..method)
    end)
end
for _,name in ipairs({"Surrender","SurrenderExit","OnSurrenderMontageEnded"}) do phaseHook("CyberneticCharacter",name) end
for _,name in ipairs({"Arrest","ArrestComplete","CancelArrest"}) do phaseHook("ReadyOrNotCharacter",name) end

for _,name in ipairs({"ESurrenderExitType","EEvidenceActorState","EAIAwarenessState"}) do
    safe(function()
        local e = StaticFindObject("/Script/ReadyOrNot."..name)
        enums[name] = {}
        e:ForEachName(function(key,value)
            enums[name][value] = key:ToString()
            log(name.." "..value.."="..key:ToString())
        end)
    end)
end

local base = "/Script/ReadyOrNot.ReadyOrNotCharacter:"
local current, sequence = nil, 0
local released
local function observe(event)
    safe(function()
        RegisterHook(base..event,function(context,arg)
            safe(function()
                local a = context:get()
                if not valid(a) then return end
                local focus = current and current.actor == id(a)
                if not focus and event ~= "PickupEvidence" then
                    if event ~= "OnItemEquipped" or not a:IsA("/Script/ReadyOrNot.SuspectCharacter") then return end
                end
                local name = id(arg:get())
                if focus and event=="OnEquippedWeaponFire" then current.fired=true end
                if focus and event=="OnItemEquipped" and name~="-" then
                    current.armed=true
                    log("equipment observed; stop retreat requests")
                end
                local prior = focus and current.weapons[name] or nil
                log(event.." actor="..id(a).." object="..name.." ownerBefore="..(prior or "untracked"))
            end)
        end)
        log("observing "..event)
    end)
end
for _,event in ipairs({"OnItemEquipped","OnEquippedWeaponFire","OnEquippedWeaponDryFire","PickupEvidence"}) do
    observe(event)
end

local function indexWeapons()
    local index = {}
    for _,w in ipairs(FindAllOf("BaseWeapon") or {}) do
        if valid(w) then index[id(w)]=id(w:GetOwner()) end
    end
    return index
end

local function custody(a)
    safe(function()
        log("custody complete="..tostring(a.bArrestComplete).." pre="..tostring(a.bPreArrested)
            .." canArrest="..tostring(a:CanArrest()).." preCuffs="..id(a.PreArrestCuffsActor))
    end)
    safe(function()
        for _,c in ipairs(FindAllOf("PlacedZipcuffs") or {}) do
            if valid(c) and distance(a,c)<200 then
                log("cuffs "..id(c).." parent="..id(c:GetAttachParentActor()).." owner="..id(c:GetOwner()))
            end
        end
    end)
end

local function nearby(a)
    for _,class in ipairs({"EvidenceActor","PickupWeaponActor","BaseWeapon","CollectedEvidenceActor"}) do
        safe(function()
            local found = {}
            for _,obj in ipairs(FindAllOf(class) or {}) do
                if valid(obj) and not obj:IsActorBeingDestroyed() then
                    local d = distance(a,obj)
                    if d <= 2500 and (class ~= "BaseWeapon" or not valid(obj:GetOwner()) or id(obj:GetOwner())==id(a)) then
                        local s = id(obj).."@"..math.floor(d).."cm owner="..id(obj:GetOwner())
                        if class == "EvidenceActor" then
                            local ok,state = pcall(function() return obj:GetEvidenceState() end)
                            if ok then s=s.." state="..tostring(enums.EEvidenceActorState[state] or state) end
                        end
                        table.insert(found,s)
                    end
                end
            end
            table.sort(found)
            log(class.." ["..table.concat(found,", ").."]")
        end)
    end
end

-- AI decision state: the controller has a bStopDecisionMaking switch and an activity queue.
local function str(v)
    if type(v)=="string" then return v end
    local ok,s=pcall(function() return v:ToString() end)
    return ok and s or tostring(v)
end
local function brain(a,tag)
    safe(function()
        local c=a:GetController()
        if not valid(c) then return log(tag.." brain: no controller") end
        local cur=c.CurrentActivity
        local okQ,q=pcall(function() return str(c:GetActivityQueueAsString()) end)
        local okA,aw=pcall(function() return c:GetAwarenessState() end)
        log(("%s brain stop=%s awareness=%s current=%s(%s) queue=%s [%s]"):format(tag,tostring(c.bStopDecisionMaking),
            okA and tostring(aw) or "?",id(cur),valid(cur) and id(cur:GetClass()) or "-",
            tostring(select(2,pcall(function() return c:GetActivityQueueCount() end))),okQ and q or "?"))
    end)
end

local function snapshot(a,ms,full)
    log(("%dms %s arrest=%s surrender=%s draw=%s pickup=%s fake=%s equipped=%s item=%s"):format(
        ms,id(a),tostring(a:IsArrested()),tostring(a:IsSurrendered()),tostring(a.bDrawingWeapon),
        tostring(a.bPickingUpWeapon),tostring(a.bIsFakeSurrender),id(a:GetEquippedWeapon()),id(a:GetEquippedItem())))
    if full then custody(a) nearby(a) brain(a,ms.."ms") end
end

-- Test release independently of the surrender-exit animation.
local function inspectCuffs(a,hide)
    local function inspect(actor,attached)
        local class = StaticFindObject("/Script/Engine.PrimitiveComponent")
        for _,entry in ipairs(actor:K2_GetComponentsByClass(class) or {}) do
            local c=entry
            if entry.get then c=entry:get() end
            if valid(c) then
                local mesh = "-"
                if c:IsA("/Script/Engine.StaticMeshComponent") then mesh=id(c.StaticMesh) end
                if c:IsA("/Script/Engine.SkeletalMeshComponent") then mesh=id(c:GetSkeletalMeshAsset()) end
                local label = (id(c).." "..mesh):lower()
                if hide then log("component "..label) end
                if attached or label:find("cuff") or label:find("ziptie") then
                    log("visual actor="..id(actor).." part="..id(c).." mesh="..mesh.." visible="..tostring(c:IsVisible()))
                    if hide and c:IsVisible() and (attached or label:find("zipcuff") or label:find("ziptie")) then
                        c:SetVisibility(false,false)
                        log("hidden "..id(c))
                    end
                end
            end
        end
    end
    safe(function() inspect(a,false) end)
    safe(function()
        local attachments={}
        a:GetAttachedActors(attachments,true,true)
        for _,entry in pairs(attachments) do
            local child=entry
            if child.get then child=child:get() end
            if valid(child) then
                log("attached "..id(child))
                inspect(child,id(child):lower():find("zipcuff")~=nil)
            end
        end
    end)
    for _,class in ipairs({"PlacedZipcuffs","Zipcuffs"}) do
        safe(function()
            for _,c in ipairs(FindAllOf(class) or {}) do
                if valid(c) and distance(a,c)<200 then
                    local parent = c:GetAttachParentActor()
                    log("near "..id(c).." parent="..id(parent).." owner="..id(c:GetOwner()))
                    if valid(parent) and parent:GetAddress()==a:GetAddress() then inspect(c,true) end
                end
            end
        end)
    end
end

local function watchCustody(a,trial)
    local last
    local function sample(n)
        if current~=trial then return end
        if not valid(a) or id(a)~=trial.actor then current=nil return log("target gone") end
        local state = ("arrest=%s complete=%s pre=%s busy=%s surrender=%s ready=%s eligible=%s canArrest=%s"):format(
            tostring(a:IsArrested()),tostring(a.bArrestComplete),tostring(a.bPreArrested),
            tostring(a:IsBeingArrested()),tostring(a:IsSurrendered()),tostring(a:IsSurrenderComplete()),
            tostring(a:IsArrestCapable(trial.pawn)),tostring(a:CanArrest()))
        if last~=state or n==240 then
            log("watch "..trial.actor.." tick="..n.." "..state)
            last=state
        end
        if a:IsArrested() and a.bArrestComplete and not a:IsBeingArrested() then
            log("arrest restored "..trial.actor)
            inspectCuffs(a,false)
            current=nil
        elseif n>=240 then
            log("watch timeout")
            current=nil
        else
            later(250,function()
                if current==trial and valid(trial.pawn) then sample(n+1) end
            end)
        end
    end
    sample(0)
end

-- Copy coordinates out of temporary path arrays before releasing the path object.
local function point(v)
    return {X=v.X,Y=v.Y,Z=v.Z}
end

-- Control experiment when every route fails: vary start point, pathfinding context and direction.
-- Each query reads only the array length, never the elements.
local function matrix(nav,a,start,player)
    local function f(v) return v and v.X and ("%.0f,%.0f,%.0f"):format(v.X,v.Y,v.Z) or "-" end
    local proj={}
    local onMesh=nav:K2_ProjectPointToNavigation(a,start,proj,nil,nil,{X=50,Y=50,Z=250})
    if not onMesh or not proj.X then return log("matrix: no projected start") end
    proj=point(proj)
    local dest
    local pos={}
    if nav:K2_GetRandomReachablePointInRadius(a,proj,pos,600,nil,nil) and pos.X then dest=point(pos) end
    if not dest then return log("matrix: no reachable destination") end
    local pp=point(player:K2_GetActorLocation())
    local function q(label,from,to,ctx)
        local path=nav:FindPathToLocationSynchronously(a,from,to,ctx,nil)
        if not valid(path) then return log("matrix "..label.." no path object") end
        local okL,len=pcall(function() return path:GetPathLength() end)
        log(("matrix %s from=%s to=%s count=%d length=%s"):format(label,f(from),f(to),#path.PathPoints,
            okL and type(len)=="number" and tostring(math.floor(len)) or "?"))
    end
    q("A raw+pawn",start,dest,a)
    q("B proj+pawn",proj,dest,a)
    q("C proj+noctx",proj,dest,nil)
    q("D reverse+noctx",dest,proj,nil)
    q("E player->dest",pp,dest,nil)
    q("F player->suspect",pp,proj,nil)
end

local function plan(a,player)
    local nav=StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1")
    if not valid(nav) then return log("no navigation system") end
    local start=point(a:K2_GetActorLocation())
    local origin=point(player:K2_GetActorLocation())
    local theta=math.atan(start.Y-origin.Y,start.X-origin.X)
    local function fmt(v)
        return v and v.X and ("%.0f,%.0f,%.0f"):format(v.X,v.Y,v.Z) or "-"
    end
    -- Diagnostics: which navigation system answers, and is the suspect on the navmesh at all?
    safe(function()
        log("nav system="..id(nav:GetNavigationSystem(a)).." start="..fmt(start))
    end)
    -- Pathfinding fails from the capsule center (about 83 cm above the floor).
    -- Verified in game: the same query succeeds once start and destination are projected onto the navmesh.
    local function snap(v)
        local ok,proj=pcall(function()
            local out={}
            if nav:K2_ProjectPointToNavigation(a,v,out,nil,nil,{X=50,Y=50,Z=250}) and out.X then return point(out) end
        end)
        return ok and proj or nil
    end
    local floor=snap(start)
    log("start projection onMesh="..tostring(floor~=nil).." projected="..fmt(floor))
    if not floor then return log("suspect is off the navmesh") end
    local center=start
    start=floor
    local best,score=nil,0
    local function consider(dest,label)
        local snapped=snap(dest)
        if not snapped then return log(label.." reject: destination off navmesh dest="..fmt(dest)) end
        dest=snapped
        local path=nav:FindPathToLocationSynchronously(a,start,dest,a,nil)
        if not valid(path) then return log(label.." reject: no path object dest="..fmt(dest)) end
        -- Struct array indices past the end may still produce a wrapper.
        -- Never use ipairs or probe for a nil sentinel on this TArray.
        local points=path.PathPoints
        local count=#points
        local okP,partial=pcall(function() return path:IsPartial() end)
        local okL,length=pcall(function() return path:GetPathLength() end)
        local info=("%s dest=%s count=%d partial=%s length=%s"):format(label,fmt(dest),count,
            okP and tostring(partial) or "?",okL and type(length)=="number" and tostring(math.floor(length)) or "?")
        if count<2 or count>32 then return log(info.." reject: point count") end
        local pts={}
        for i=1,count do
            pts[i]=point(points[i])
        end
        local tail=pts[#pts]
        local dx,dy=tail.X-start.X,tail.Y-start.Y
        local gain=dx*math.cos(theta)+dy*math.sin(theta)
        local reach=math.sqrt(dx*dx+dy*dy)
        local value=reach+gain
        info=info..(" tail=%s reach=%.0f gain=%.0f"):format(fmt(tail),reach,gain)
        if gain<0 then return log(info.." reject: toward player") end
        if reach<=160 then return log(info.." reject: too short") end
        log(info.." ok value="..math.floor(value))
        if value>score then best,score=pts,value end
    end
    for _,angle in ipairs({0,0.72,-0.72,1.45,-1.45}) do
        local dest=point(start)
        dest.X=start.X+650*math.cos(theta+angle)
        dest.Y=start.Y+650*math.sin(theta+angle)
        consider(dest,"long"..angle)
        if score>1100 then break end
    end
    if not best then
        for _,angle in ipairs({0,1.1,-1.1}) do
            local dest=point(start)
            dest.X=start.X+280*math.cos(theta+angle)
            dest.Y=start.Y+280*math.sin(theta+angle)
            consider(dest,"short"..angle)
        end
    end
    if not best then
        safe(function()
            for i=1,5 do
                local pos={}
                if nav:K2_GetRandomReachablePointInRadius(a,start,pos,850,nil,nil) then
                    if pos.X then consider(pos,"random"..i) else log("missing nav vector") break end
                else
                    log("random"..i.." reject: no reachable point")
                end
            end
        end)
    end
    if not best then safe(function() matrix(nav,a,center,player) end) end
    log("path points="..tostring(best and #best or 0))
    return best
end

-- Short bounded steering fallback along a verified route; never teleport.
local function steer(a,trial,pts)
    local index,steps,stalled=2,0,0
    local previous=point(a:K2_GetActorLocation())
    local function advance()
        if current~=trial or trial.interrupted or trial.armed or trial.fired or not valid(a)
            or id(a)~=trial.actor or a:IsArrested() or a:IsSurrendered() or a:IsBeingArrested()
            or valid(a:GetEquippedItem()) or not a:IsActiveForMovement() then return end
        local here=a:K2_GetActorLocation()
        local dx,dy=pts[index].X-here.X,pts[index].Y-here.Y
        local length=math.sqrt(dx*dx+dy*dy)
        if length<55 then
            index=index+1
            if index>#pts then return log("steering reached destination") end
        else
            a:AddMovementInput({X=dx/length,Y=dy/length,Z=0},1,false)
        end
        steps=steps+1
        if steps%25==0 then
            if (here.X-previous.X)^2+(here.Y-previous.Y)^2<25 then stalled=stalled+1 else stalled=0 end
            previous=point(here)
        end
        if steps>=240 or stalled>=3 then return log("steering stopped steps="..steps) end
        later(20,advance)

    end
    log("steering started")
    advance()
end

-- Give the native PickupItemActivity for the nearest real, unowned weapon on the floor.
-- The game walks the suspect there and equips that same weapon object; nothing is spawned.
local function givePickup(a,radius,tag)
    local gun,best=nil,radius
    for _,w in ipairs(FindAllOf("BaseWeapon") or {}) do
        if valid(w) and not w:IsActorBeingDestroyed() and not valid(w:GetOwner()) then
            local r=distance(a,w)
            if r<best then gun,best=w,r end
        end
    end
    if not gun then log(tag..": no unowned weapon within "..math.floor(radius/100).."m") return end
    local mgr=FindFirstOf("ActivityManager")
    local cls=StaticFindObject("/Script/ReadyOrNot.PickupItemActivity")
    if not valid(mgr) or not valid(cls) then log(tag..": manager="..id(mgr).." class="..id(cls)) return end
    local c=a:GetController()
    local act=mgr:CreateActivity(c,cls,FText("Pick up weapon"),0)
    if not valid(act) then log(tag..": CreateActivity returned nothing") return end
    act.PickupItem=gun
    safe(function() act.SearchRadius=math.max(act.SearchRadius or 0,best+200) end)
    safe(function() act:SetLocation(gun:K2_GetActorLocation(),true,{X=50,Y=50,Z=250}) end)
    local given=mgr:GiveActivityTo(act,a,true,false)
    log(("%s %s target=%s@%.0fcm given=%s"):format(tag,id(act),id(gun),best,tostring(given)))
    if given then return gun,act end
end

-- Restraint leaves the controller deaf and blind on some builds; restore senses, then hand over the
-- controller's own combat activity so native combat logic decides whether and how to fight.
local function senses(a,tag)
    safe(function()
        local c=a:GetController()
        log(tag.." senses disabled="..tostring(c.bDisableSensePerception).." tracked="..id(c:GetTrackedTarget()))
        if c.bDisableSensePerception then
            c.bDisableSensePerception=false
            log(tag.." senses restored")
        end
    end)
end
-- A real pickup is required. Never enqueue, cache, or construct combat activities.
local function restoreCombat(a,t)
    if current~=t or t.rebindTried or t.interrupted or t.fired or not t.engaged
        or not valid(t.pawn) or not valid(a) or id(a)~=t.actor then return "stale" end
    if not t.pawn:HasAuthority() or not StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(t.pawn) then
        return "offline only"
    end
    local gun=a:GetEquippedWeapon()
    if not namedObject(gun) or not namedObject(t.gun) or gun:GetAddress()~=t.gun:GetAddress()
        or id(gun)~=t.gunName or gun:IsActorBeingDestroyed() then return "weapon mismatch" end
    if a:IsArrested() or a:IsBeingArrested() or a:IsSurrendered() or a:IsActorBeingDestroyed()
        or a.bIsFakeSurrender or not a:IsActiveForMovement() then return "inactive" end
    local c=a:GetController()
    if not valid(c) or c:IsActorBeingDestroyed() or id(c)~=t.controllerName then return "controller changed" end
    if namedObject(c.CombatActivity) or namedObject(c:GetCombatActivity()) then return "already active" end
    if a.bPickingUpWeapon or a:IsExitingSurrender() or c:GetActivityQueueCount()~=0
        or namedObject(c.CurrentActivity) then return "busy" end
    t.rebindTried=true
    phase(a,"before:rebind")
    c:UnPossess()
    if valid(a) and not valid(a:GetController()) and valid(c) and not c:IsActorBeingDestroyed() then
        c:Possess(a)
    end
    if not valid(a) or not valid(a:GetController()) then return "controller missing" end
    phase(a,"after:rebind")
    return namedObject(a:GetController().CombatActivity) and "restored" or "no combat"
end

-- Cuffing destroys the controller's SuspectCombatActivity, armed or not. Re-possessing with the same
-- controller lets the game build a fresh one natively (verified after pickup). Do it right after the
-- surrender exit too, so an unarmed freed suspect can still flee, comply or fight natively.
local function releaseRebind(a,t)
    local c=a:GetController()
    if not valid(c) or c:IsActorBeingDestroyed() then return "no controller" end
    if namedObject(c.CombatActivity) then return "already active" end
    if a:IsArrested() or a:IsBeingArrested() or a:IsSurrendered() or a:IsExitingSurrender()
        or a.bPickingUpWeapon or a.bIsFakeSurrender or not a:IsActiveForMovement() then return "busy" end
    phase(a,"before:releaseRebind")
    c:UnPossess()
    if valid(a) and not valid(a:GetController()) and valid(c) and not c:IsActorBeingDestroyed() then
        c:Possess(a)
    end
    if not valid(a) or not valid(a:GetController()) then return "controller missing" end
    phase(a,"after:releaseRebind")
    return namedObject(a:GetController().CombatActivity) and "restored" or "no combat"
end

local function engage(a,t)
    senses(a,"pickup")
    phase(a,"pickupComplete")
    local function attempt(n)
        local result=restoreCombat(a,t)
        log("auto combat "..t.actor.." attempt="..n.." result="..result)
        if result=="busy" and n<6 then
            later(500,function() attempt(n+1) end)
        elseif result=="restored" or result=="already active" then
            for _,ms in ipairs({500,2000,5000,10000,20000}) do
                later(ms,function()
                    if current~=t or not valid(a) or id(a)~=t.actor then return end
                    local c=a:GetController()
                    if not valid(c) then return end
                    local tag="combat+"..ms
                    brain(a,tag)
                    log(tag.." active="..tostring(a:IsActiveForCombat()).." tracked="..id(c:GetTrackedTarget()).." fired="..tostring(t.fired))
                end)
            end
        end
    end
    later(1200,function() attempt(1) end)
end

local function retreat(a,trial,n,d)
    if n%30~=20 or n>200 then return end
    log(("route gate tick=%d armed=%s fired=%s validPlayer=%s distance=%.0f busy=%s exiting=%s drawing=%s lock=%s"):format(
        n,tostring(trial.armed),tostring(trial.fired),tostring(valid(trial.pawn)),d,
        tostring(a:IsBeingArrested()),tostring(a:IsExitingSurrender()),tostring(a.bDrawingWeapon),tostring(a.bMovementLocked)))
    -- Native AI may walk a freed suspect a few metres on its own (MoveToActivity). That used to block
    -- the pickup decision forever (d>100), leaving him unarmed, without combat and unable to react.
    if trial.armed or trial.fired or not valid(trial.pawn) then return end
    if a:IsArrested() or a:IsBeingArrested() or a:IsSurrendered() or (n==20 and a:IsExitingSurrender())
        or a.bIsFakeSurrender or a.bPickingUpWeapon or a.bDrawingWeapon or valid(a:GetEquippedItem()) then return end
    local ai=a:GetController()
    if not valid(ai) then return log("no controller") end
    if a.bMovementLocked then
        log("unlocking movement after surrender exit")
        a:UnlockMovement()
    end
    local status=ai:GetMoveStatus()
    log("route check status="..tostring(status).." active="..tostring(a:IsActiveForMovement()))
    safe(function()
        log("controller="..id(ai).." class="..id(ai:GetClass()).." pathFollowing="..id(ai.PathFollowingComponent))
    end)
    if trial.pickup then
        -- GiveActivityTo can return true while the activity never runs; verify progress and retry.
        local gun=trial.gun
        local gone=not valid(gun) or valid(gun:GetOwner())
        local r=gone and -1 or distance(a,gun)
        log(("pickup check try=%d gun=%s gone=%s range=%.0f start=%.0f act=%s current=%s"):format(trial.tries,id(gun),
            tostring(gone),r,trial.gunStart,tostring(valid(trial.act)),id(ai.CurrentActivity)))
        if gone or r<trial.gunStart-50 then return end
        if trial.tries<3 then
            trial.tries=trial.tries+1
            local g,act=givePickup(a,1200,"retry pickup")
            if g then trial.gunName=id(g) trial.gun,trial.act,trial.gunStart=g,act,distance(a,g) return end
        end
        log("pickup stalled; falling back to flee")
        trial.pickup=false
    end
    if trial.steering then return end
    -- First give him back a native combat activity (no weapon needed), then decide on the next check.
    if not trial.rebound then
        local result=releaseRebind(a,trial)
        brain(a,"release rebind "..result)
        if result=="busy" then return end
        trial.rebound=true
        if result=="restored" then return end
    end
    -- Decide once: go for a real dropped weapon nearby (overrides native moves), otherwise flee.
    if not trial.decided then
        trial.decided=true
        senses(a,"release")
        local g,act=givePickup(a,1200,"auto pickup")
        if g then
            trial.controllerName=id(ai)
            trial.gunName=id(g)
            trial.pickup,trial.gun,trial.act,trial.tries,trial.gunStart=true,g,act,1,distance(a,g)
            return
        end
    end
    -- Flee only from a standstill near the release point; native movement already counts as leaving.
    if status~=0 or d>100 then return end
    local away=trial.pawn
    if valid(trial.helper) and not away:IsA("/Script/ReadyOrNot.PlayerCharacter") then away=trial.helper end
    local pts=plan(a,away)
    if not pts then return log("no reachable destination") end
    local dest=pts[#pts]
    local result=ai:MoveToLocation(dest,50,true,true,false,false,nil,true)
    log("nav result="..tostring(result))
    if result==0 then
        trial.steering=true
        steer(a,trial,pts)
    end
end

-- Observe displacement before and after any fallback navigation request.
local function watchMovement(a,trial)
    local start=a:K2_GetActorLocation()
    local x,y=start.X,start.Y
    local peak=0
    local function sample(n)
        if current~=trial then return end
        if not valid(a) or id(a)~=trial.actor then
            current=nil
            return log("movement target gone")
        end
        local p=a:K2_GetActorLocation()
        local d=math.sqrt((p.X-x)^2+(p.Y-y)^2)
        peak=math.max(peak,d)
        local equipped=id(a:GetEquippedWeapon())
        if equipped~="-" then trial.armed=true end
        if n<10 or n%10==0 or (a:IsArrested() and not trial.native) or equipped~=trial.last then
            log(("motion %s tick=%d displacement=%.0fcm peak=%.0fcm weapon=%s item=%s fake=%s pickup=%s surrender=%s arrest=%s controller=%s"):format(
                trial.actor,n,d,peak,equipped,id(a:GetEquippedItem()),tostring(a.bIsFakeSurrender),
                tostring(a.bPickingUpWeapon),tostring(a:IsSurrendered()),tostring(a:IsArrested()),id(a:GetController())))
        end
        trial.last=equipped
        if n==1 or n==20 or n==50 or n==100 or n==200 then brain(a,"tick="..n) end
        -- After a native pickup completes, hand over the controller's combat activity once.
        if trial.pickup and equipped~="-" and not a.bPickingUpWeapon and not trial.engaged then
            trial.engaged=true
            log("pickup complete with "..equipped)
            engage(a,trial)
        end
        if trial.native then
            -- Native free test: observe only, never issue movement.
            local pick=tostring(a.bPickingUpWeapon)
            local status="-"
            safe(function() status=tostring(a:GetController():GetMoveStatus()) end)
            local state=("arrest=%s surrender=%s exiting=%s pickup=%s draw=%s move=%s"):format(tostring(a:IsArrested()),
                tostring(a:IsSurrendered()),tostring(a:IsExitingSurrender()),pick,tostring(a.bDrawingWeapon),status)
            if state~=trial.state then
                log(("native %s tick=%d displacement=%.0fcm %s"):format(trial.actor,n,d,state))
                trial.state=state
            end
            if n>=300 then
                log(("motion end %s peak=%.0fcm weaponObserved=%s fired=%s"):format(
                    trial.actor,peak,tostring(trial.armed),tostring(trial.fired)))
                current=nil
                return
            end
            return later(100,function() sample(n+1) end)

        end
        if a:IsBeingArrested() or a:IsArrested() or (n>=10 and a:IsSurrendered()) then trial.interrupted=true end
        if not trial.interrupted then
            safe(function() retreat(a,trial,n,d) end)
        elseif n==20 then log("interrupted by arrest or surrender") end
        if n>=300 or a:IsArrested() then
            log(("motion end %s peak=%.0fcm weaponObserved=%s fired=%s"):format(
                trial.actor,peak,tostring(trial.armed),tostring(trial.fired)))
            current=nil
            return
        end
        later(100,function() sample(n+1) end)

    end
    sample(0)
end

local function run(release,preserve,allyTarget,helper)
    local pc
    for _,p in ipairs(FindAllOf("PlayerController") or {}) do
        if p:IsLocalPlayerController() then pc=p end
    end
    if not valid(pc) then return log("no player") end
    local pawn=pc:K2_GetPawn()
    if not valid(pawn) or not pawn:HasAuthority() then return log("no authority") end
    local gs=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if not gs:IsStandalone(pawn) then return log("offline only") end
    local target,d=allyTarget,300
    if not target then
        for _,a in ipairs(FindAllOf("SuspectCharacter") or {}) do
            if valid(a) and a:IsArrested() and not a:IsArrestedAndDead() and not a:IsArrestedAndIncapacitated() then
                local r=distance(a,pawn)
                if r<d then target,d=a,r end
            end
        end
    end
    if not target then return log("no conscious arrested suspect within 3m") end
    log((release and "TRIAL " or "BASELINE ")..id(target))
    snapshot(target,0,true)
    if not release then return inspectCuffs(target,false) end
    if preserve and not target:IsSurrendered() then return log("requires surrender") end
    if target.bArrestComplete~=true or target.bArrestedAsRagdoll or target:IsBeingArrested() then
        return log("unsupported arrest state")
    end
    sequence=sequence+1
    if not preserve then
        if enums.ESurrenderExitType[1]~="ESurrenderExitType::Default" then return log("Default unavailable") end
        if not target:IsSurrendered() or valid(target:GetEquippedWeapon()) or valid(target:GetEquippedItem())
            or target.bIsFakeSurrender then return log("requires an empty-handed surrendered suspect") end
        if not valid(target:GetController()) then return log("no AI controller") end
    end
    local trial={actor=id(target),number=sequence,weapons=indexWeapons(),pawn=pawn,helper=helper,armed=false,fired=false}
    released=nil
    current=trial
    safe(function() phase(target,"before:release") end)
    target.bArrestComplete=false
    safe(function() phase(target,"after:releaseFlag") end)
    if target:IsArrested() then
        target.bArrestComplete=true
        current=nil
        return log("still arrested; flag restored")
    end
    if preserve then
        trial.pawn=pawn
        log("preserving surrender "..trial.actor)
        safe(function() inspectCuffs(target,true) end)
        return watchCustody(target,trial)
    end
    local ok,accepted=pcall(function()
        local can=target:CanExitSurrender()
        log("exit gate can="..tostring(can).." complete="..tostring(target:IsSurrenderComplete())
            .." exiting="..tostring(target:IsExitingSurrender()).." everFake="..tostring(target.bHasEverFakeSurrendered)
            .." anim="..tostring(target.bHasPlayedSurrenderAnim).." playing="..tostring(target.bIsPlayingSurrenderAnim)
            .." since="..tostring(target.TimeSurrendered))
        -- Probe: try the Default exit even when the gate says no, to learn whether the gate is the only blocker.
        return target:SurrenderExit(1,(helper or pawn):K2_GetActorLocation())
    end)
    if not ok or not accepted then
        if target:IsSurrendered() then target.bArrestComplete=true end
        current=nil
        return log("exit rejected "..tostring(accepted).." arrest="..tostring(target:IsArrested()))
    end
    log("unarmed Default exit accepted lock="..tostring(target.bMovementLocked))
    safe(function() inspectCuffs(target,true) end)
    released=trial
    trial.unarmed=true
    trial.target=target
    watchMovement(target,trial)
end
local function bind(key,release,preserve)
    RegisterKeyBind(key,{ModifierKey.SHIFT},function()
        ExecuteInGameThread(function() safe(function() run(release,preserve) end) end)
    end)
end
bind(Key.F5,true,true)
bind(Key.F7,false)
-- Diagnostic recovery only. Never force a weapon or choose a different suspect.
bind(Key.F8,true,false)

-- Native free test: let the game's own free routine undo the arrest, then observe without intervening.
for _,fn in ipairs({"/Script/ReadyOrNot.PlayerCharacter:LocalFreeFeed","/Script/ReadyOrNot.PlayerCharacter:Server_FreefeedMessage"}) do
    safe(function()
        RegisterHook(fn,function(context,freer,victim)
            safe(function() log("free feed "..fn:match(":(.+)$").." freer="..id(freer:get()).." victim="..id(victim:get())) end)
        end)
        log("observing "..fn:match(":(.+)$"))
    end)
end
RegisterKeyBind(Key.F6,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local pc
            for _,p in ipairs(FindAllOf("PlayerController") or {}) do
                if p:IsLocalPlayerController() then pc=p end
            end
            if not valid(pc) then return log("no player") end
            local pawn=pc:K2_GetPawn()
            if not valid(pawn) or not pawn:HasAuthority() then return log("no authority") end
            if not StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(pawn) then return log("offline only") end
            if current then return log("another trial in progress") end
            local target,d=nil,300
            for _,a in ipairs(FindAllOf("SuspectCharacter") or {}) do
                if valid(a) and a:IsArrested() and not a:IsArrestedAndDead() and not a:IsArrestedAndIncapacitated() then
                    local r=distance(a,pawn)
                    if r<d then target,d=a,r end
                end
            end
            if not target then return log("native free: no conscious arrested suspect within 3m") end
            sequence=sequence+1
            local trial={actor=id(target),number=sequence,weapons=indexWeapons(),pawn=pawn,armed=false,fired=false,native=true}
            log("NATIVE FREE "..trial.actor)
            snapshot(target,0,true)
            local ok,err=pcall(function() pawn:Server_InstaStartFree(target) end)
            log("Server_InstaStartFree called ok="..tostring(ok).." "..tostring(err or ""))
            if not ok then return end
            current=trial
            trial.target=target
            released=trial -- lets Shift+F4 request surrender afterwards
            safe(function() inspectCuffs(target,false) end)
            watchMovement(target,trial)
            later(3000,function()
                if valid(target) then
                    safe(function() snapshot(target,3000,false) end)
                    safe(function() inspectCuffs(target,false) end)
                end
            end)
        end)
    end)
end)
RegisterKeyBind(Key.F4,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local t=released
            if not t or not valid(t.pawn) or not valid(t.target) or not t.pawn:IsA("/Script/ReadyOrNot.PlayerCharacter") then return log("no released suspect") end
            local a=t.target
            if current and current~=t and current.source~=t then return log("another trial in progress") end
            if not t.pawn:HasAuthority() or not StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(t.pawn) then return end
            if id(a)~=t.actor or distance(a,t.pawn)>1000
                or a:IsArrested() or a:IsBeingArrested() or valid(a:GetEquippedWeapon()) then
                return log("recovery requires the last active unarmed target within 10m")
            end
            t.interrupted=true
            if current and current.source==t and current.pending then return log("recovery pending") end
            local recovery={actor=t.actor,pawn=t.pawn,weapons=t.weapons,source=t,pending=true}
            current=recovery
            local function request(attempt)
                if current~=recovery or not valid(a) or not valid(t.pawn) or id(a)~=t.actor then return end
                recovery.pending=false
                if a:IsArrested() or a:IsBeingArrested() or valid(a:GetEquippedWeapon())
                    or distance(a,t.pawn)>1000 then current=nil return end
                if a:IsSurrendered() then
                    log("surrender confirmed "..t.actor)
                    return watchCustody(a,recovery)
                end
                if attempt>4 then
                    current=nil
                    return log("surrender unconfirmed; Shift+F4 can retry")
                end
                if not a:IsExitingSurrender() then
                    a:Surrender()
                    log("recovery attempt "..attempt)
                end
                recovery.pending=true
                later(1250,function() request(attempt+1) end)

            end
            request(1)
        end)
    end)
end)
-- Issue #3 research: find how the game makes a suspect pick up a dropped weapon.

-- Shift+F9 writes a reflection dump of AI and pickup related classes next to this script.
local function lower(s) return tostring(s):lower() end
local function matches(s,words)
    s=lower(s)
    for _,w in ipairs(words) do if s:find(w,1,true) then return true end end
    return false
end
local classWords={"suspect","cybernetic","activity","pickup","evidence","flee","brain","behav","squad","aicontroller","aiaction","aitask","goal"}
local funcWords={"pick","grab","scaveng","loot","drop","flee","escape","free","release","untie","rescue","surrender","arrest","activity","weapon"}
local function describe(fn)
    local params={}
    safe(function()
        fn:ForEachProperty(function(p)
            table.insert(params,p:GetClass():GetFName():ToString().."="..p:GetFName():ToString())
        end)
    end)
    return fn:GetFName():ToString().." "..table.concat(params," ")
end
local function dump()
    local dir=(debug.getinfo(1,"S").source:match("^@(.*[\\/])") or "")
    local path=dir.."class-dump.txt"
    local out=io.open(path,"w")
    if not out then return log("dump: cannot write "..path) end
    local classes,names,hits=0,{},{}
    ForEachUObject(function(obj) pcall(function()
        if obj and obj:IsValid() and obj:GetClass():GetFName():ToString()=="Class" then
            local full=obj:GetFullName()
            local name=full:match("/Script/ReadyOrNot%.(.+)$")
            if name then
                classes=classes+1
                table.insert(names,name)
                local wholeClass=matches(name,classWords)
                local lines={}
                safe(function()
                    obj:ForEachFunction(function(fn)
                        local fname=fn:GetFName():ToString()
                        if wholeClass or matches(fname,funcWords) then table.insert(lines,"  Function "..describe(fn)) end
                    end)
                end)
                if wholeClass then
                    safe(function()
                        obj:ForEachProperty(function(p)
                            table.insert(lines,"  "..p:GetClass():GetFName():ToString().." "..p:GetFName():ToString())
                        end)
                    end)
                end
                if #lines>0 then
                    local super="-"
                    safe(function() super=obj:GetSuperStruct():GetFName():ToString() end)
                    table.insert(hits,"Class "..name.." : "..super.."\n"..table.concat(lines,"\n"))
                end
            end
        end
    end) end)
    table.sort(names)
    out:write("== Matching ReadyOrNot classes and members\n\n",table.concat(hits,"\n\n"),"\n\n")
    out:write("== All ReadyOrNot classes ("..classes..")\n",table.concat(names,"\n"),"\n")
    out:close()
    log(("dump: %d classes, %d with matches, written to %s"):format(classes,#hits,path))
end
RegisterKeyBind(Key.F9,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function() log("dump: started, the game may pause briefly") safe(dump) end)
end)

-- Watch every suspect for the native weapon pickup flag and log the moment it rises.
-- One rescue at a time. Tick every 500 ms in the existing game-thread watcher.
local rescue={on=true,tick=0,cool={},radius=1500,reach=150,guard=1000,hold=8}
local function offlinePawn()
    for _,pc in ipairs(FindAllOf("PlayerController") or {}) do
        if valid(pc) and pc:IsLocalPlayerController() then
            local p=pc:K2_GetPawn()
            if valid(p) and p:HasAuthority() and StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(p) then
                return p
            end
        end
    end
end
local function captured(a)
    if not valid(a) or a:IsActorBeingDestroyed() or not a:IsArrested() or not a.bArrestComplete
        or a:IsBeingArrested() or a:IsArrestedAndDead() or a:IsArrestedAndIncapacitated()
        or a.bArrestedAsRagdoll or not a:IsSurrendered() or a.bIsFakeSurrender
        or valid(a:GetEquippedItem()) or not valid(a:GetController()) then return false end
    return not valid(a:GetAttachParentActor())
end
local function available(a)
    if not valid(a) or a:IsActorBeingDestroyed() or a:IsArrested() or a:IsBeingArrested()
        or a:IsSurrendered() or a:IsExitingSurrender() or a.bPickingUpWeapon or a.bIsFleeing
        or a:IsPlayingDead() or a:IsTakingHostage() or a:IsPlayingStunAnimation()
        or not a:IsActiveForMovement() or a.bMovementLocked then return false end
    local c=a:GetController()
    return valid(c) and not id(c.CurrentActivity):find("CombatActivity",1,true)
end
-- IsSameFaction is false between a free suspect and a cuffed one, so it blocked every rescue.
-- Both sides are already SuspectCharacter; log the faction and team values once per pair and allow.
local factionSeen={}
local function ally(h,t)
    local key=id(h).." -> "..id(t)
    if not factionSeen[key] then
        factionSeen[key]=true
        local function q(fn) local ok,v=pcall(fn) return ok and tostring(v) or "?" end
        log(("ALLY faction %s same=%s teamH=%s teamT=%s (ignored)"):format(key,
            q(function() return h:IsSameFaction(t) end),
            q(function() return h:GetController():GetTeam() end),
            q(function() return t:GetController():GetTeam() end)))
    end
    return true
end
local function guarded(h,t,guards)
    for _,g in ipairs(guards) do
        if valid(g) and (distance(h,g)<=rescue.guard or distance(t,g)<=rescue.guard)
            and h:HasLineOfSightToCharacter(g) then return true end
    end
    return false
end
-- A helper on another floor got a "successful" move that stopped 3.5 m short and 85 cm below the
-- prisoner. Check the real path first: it must be complete and end within reach on the same level.
local function rescuePath(h,t)
    local nav=StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1")
    if not valid(nav) then return nil,"no nav" end
    local ext={X=75,Y=75,Z=250}
    local from,to={}, {}
    if not nav:K2_ProjectPointToNavigation(h,point(h:K2_GetActorLocation()),from,nil,nil,ext) or not from.X then return nil,"helper off navmesh" end
    if not nav:K2_ProjectPointToNavigation(h,point(t:K2_GetActorLocation()),to,nil,nil,ext) or not to.X then return nil,"prisoner off navmesh" end
    from,to=point(from),point(to)
    local path=nav:FindPathToLocationSynchronously(h,from,to,h,nil)
    if not valid(path) then return nil,"no path object" end
    local count=#path.PathPoints
    if count<2 or count>64 then return nil,"path points="..count end
    local okP,partial=pcall(function() return path:IsPartial() end)
    if okP and partial==true then return nil,"partial path" end
    local tail=point(path.PathPoints[count])
    local gap=math.sqrt((tail.X-to.X)^2+(tail.Y-to.Y)^2)
    if gap>rescue.reach-30 or math.abs(tail.Z-to.Z)>60 then
        return nil,("path ends %.0fcm away dz=%.0fcm"):format(gap,tail.Z-to.Z)
    end
    return tail
end
local function rescueMove(h,t)
    local dest,why=rescuePath(h,t)
    if not dest then log("ALLY unreachable: "..why) return false end
    local result=h:GetController():MoveToLocation(dest,65,true,true,false,false,nil,false)
    log("ALLY route="..tostring(result))
    return result==2 or result==1
end
local function cancelRescue(reason)
    local j=rescue.job
    rescue.job=nil
    if not j then return end
    rescue.cool[j.key]=rescue.tick+24
    if j.frozen and valid(j.frozen) then j.frozen.bStopDecisionMaking=false end
    log("ALLY end "..j.key.." "..reason)
end
local function startRescue(suspects,guards)
    local best,why=rescue.radius+1,"no eligible prisoner"
    local chosen
    for _,t in ipairs(suspects) do
        if captured(t) then
            why="no available ally within 15m"
            for _,h in ipairs(suspects) do
                if h~=t and valid(h) then
                    local d=distance(h,t)
                    if d<best and d<=rescue.radius and available(h) then
                        local key=id(h).." -> "..id(t)
                        if (rescue.cool[key] or 0)>rescue.tick then why="cooldown"
                        elseif not ally(h,t) then why="different faction"
                        elseif not h:HasLineOfSightToCharacter(t) then why="no sight"
                        elseif guarded(h,t,guards) then why="visible police"
                        elseif d>rescue.reach and not rescuePath(h,t) then
                            why="no path"
                            rescue.cool[key]=rescue.tick+24
                        else
                            best=d
                            chosen={key=key,h=id(h),t=id(t),start=rescue.tick,held=0,origin=point(t:K2_GetActorLocation())}
                        end
                    end
                end
            end
        end
    end
    if chosen then
        rescue.job=chosen
        log(("ALLY selected %s range=%.0fcm"):format(chosen.key,best))
    elseif why~=rescue.why or rescue.tick%20==0 then
        rescue.why=why
        log("ALLY idle "..why)
    end
end
local function rescueTick()
    rescue.tick=rescue.tick+1
    local p=offlinePawn()
    if not p then
        rescue.gap=(rescue.gap or 0)+1
        if rescue.gap>6 then cancelRescue("no offline pawn") end
        return
    end
    rescue.gap=0
    local playing=p:IsA("/Script/ReadyOrNot.PlayerCharacter")
    if id(p)~=rescue.pawn then
        if playing then
            cancelRescue("new player")
            rescue.on=true
            rescue.cool={}
            rescue.why=nil
        end
        rescue.pawn=id(p)
        log("ALLY session "..rescue.pawn.." enabled="..tostring(rescue.on).." playing="..tostring(playing))
    end
    if not rescue.on then return end
    if current and current.helper and valid(current.target) and current.target:HasAuthority() then current.pawn=p end
    if current then return cancelRescue("release watcher active") end
    local suspects=FindAllOf("SuspectCharacter") or {}
    local guards={}
    if playing then guards[1]=p end
    for _,g in ipairs(FindAllOf("SWATCharacter") or {}) do guards[#guards+1]=g end
    if not rescue.job then startRescue(suspects,guards) end
    local j=rescue.job
    if not j then return end
    local h,t
    for _,a in ipairs(suspects) do
        if id(a)==j.h then h=a elseif id(a)==j.t then t=a end
    end
    if not h or not t or not captured(t) or not available(h) or not ally(h,t) then
        return cancelRescue("ineligible")
    end
    if guarded(h,t,guards) then return cancelRescue("police") end
    local pos=t:K2_GetActorLocation()
    if (pos.X-j.origin.X)^2+(pos.Y-j.origin.Y)^2+(pos.Z-j.origin.Z)^2>90^2 then return cancelRescue("prisoner moved") end
    local d=distance(h,t)
    if d>rescue.radius or rescue.tick-j.start>40 then return cancelRescue("timeout or distance") end
    -- Corners break sight while walking; only require it once the helper is next to the prisoner.
    if j.held>0 and not h:HasLineOfSightToCharacter(t) then return cancelRescue("lost sight") end
    local hp=h:K2_GetActorLocation()
    local horizontal=math.sqrt((hp.X-pos.X)^2+(hp.Y-pos.Y)^2)
    local height=math.abs(hp.Z-pos.Z)
    if (rescue.tick-j.start)%4==0 then
        log(("ALLY approach %.0fcm dz=%.0fcm held=%d"):format(horizontal,height,j.held))
    end
    if horizontal>rescue.reach+(j.held>0 and 60 or 0) or height>110 then
        if j.held>0 then return cancelRescue("moved apart") end
        if not j.sent or (rescue.tick-j.sent>=6 and h:GetController():GetMoveStatus()==0) then
            if not rescueMove(h,t) then return cancelRescue("unreachable") end
            j.sent=rescue.tick
        end
        return
    end
    if j.held==0 then
        -- Native wandering walked the helper away mid-assist; hold him in place until release.
        local hc=h:GetController()
        safe(function() hc:StopMovement() end)
        hc.bStopDecisionMaking=true
        j.frozen=hc
        log("ALLY assisting "..j.key)
    end
    j.held=j.held+1
    if j.held<=rescue.hold then return end
    cancelRescue("releasing")
    run(true,false,t,h)
end
RegisterKeyBind(Key.F3,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local p=offlinePawn()
            if not p then return log("ALLY requires offline mission") end
            rescue.pawn=id(p)
            if rescue.on then
                rescue.on=false
                cancelRescue("toggled off")
                return log("ALLY OFF")
            end
            rescue.on=true
            rescue.pawn=id(p)
            rescue.why=nil
            log("ALLY ON "..rescue.pawn)
        end)
    end)
end)
local halfTick=false

local picking={}
local function watchPickups()
    safe(function()
        local seen={}
        for _,a in ipairs(FindAllOf("SuspectCharacter") or {}) do
            if valid(a) then
                local key=id(a)
                seen[key]=true
                safe(function() phase(a,"poll") end)
                local now=a.bPickingUpWeapon==true
                if now and not picking[key] then
                    log(("PICKUP START %s surrender=%s arrest=%s fake=%s exiting=%s equipped=%s item=%s controller=%s"):format(
                        key,tostring(a:IsSurrendered()),tostring(a:IsArrested()),tostring(a.bIsFakeSurrender),
                        tostring(a:IsExitingSurrender()),id(a:GetEquippedWeapon()),id(a:GetEquippedItem()),id(a:GetController())))
                    nearby(a)
                    brain(a,"pickup")
                elseif picking[key] and not now then
                    log(("PICKUP END %s equipped=%s item=%s"):format(key,id(a:GetEquippedWeapon()),id(a:GetEquippedItem())))
                end
                picking[key]=now or nil
            end
        end
        for key in pairs(combatState) do if not seen[key] then combatState[key]=nil end end
        for key in pairs(picking) do if not seen[key] then picking[key]=nil end end
    end)
    halfTick=not halfTick
    if halfTick then
        local ok,err=pcall(rescueTick)
        if not ok then
            rescue.on=false
            cancelRescue("error")
            log("ALLY disabled: "..tostring(err))
        end
    end
    later(250,watchPickups)
end
later(5000,watchPickups)

-- Experiments on the last released suspect. Both hand control back to native AI and only observe.
local function releasedTarget(tag)
    local t=released
    if not t or not valid(t.target) or not valid(t.pawn) or id(t.target)~=t.actor then
        log(tag..": no released suspect, use Shift+F8 first") return
    end
    local a=t.target
    if a:IsArrested() or a:IsBeingArrested() then log(tag..": suspect is arrested again") return end
    if distance(a,t.pawn)>1500 then log(tag..": released suspect is farther than 15m") return end
    if not valid(a:GetController()) then log(tag..": no controller") return end
    return a,t
end
local function observeNative(a,t,tag)
    sequence=sequence+1
    local trial={actor=t.actor,number=sequence,weapons=indexWeapons(),pawn=t.pawn,armed=false,fired=false,native=true,target=a}
    log(tag.." observing "..t.actor)
    current=trial
    released=trial
    watchMovement(a,trial)
end

-- Shift+F11: give the native PickupItemActivity for the nearest real, unowned weapon on the floor.
RegisterKeyBind(Key.F11,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local a,t=releasedTarget("pickup activity")
            if not a then return end
            if valid(a:GetEquippedWeapon()) then return log("pickup activity: suspect already holds a weapon") end
            brain(a,"pickup before")
            local gun=givePickup(a,1500,"pickup activity")
            if not gun then return end
            brain(a,"pickup after")
            observeNative(a,t,"pickup activity")
            current.gun,current.gunName,current.controllerName=gun,id(gun),id(a:GetController())
            current.pickup=true
        end)
    end)
end)

log("ally default ON, spectator enabled: Shift+F3 toggle, Shift+F8 release, pickup and restore; F10/F12 experiments disabled")
