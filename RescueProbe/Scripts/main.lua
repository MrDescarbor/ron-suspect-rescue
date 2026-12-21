-- Suspect Rescue for Ready or Not (UE4SS Lua).
-- A free suspect cuts a cuffed ally loose. The freed suspect gets a native combat activity back,
-- picks up a real weapon lying nearby or runs, and the game's own AI takes over from there.
-- Runs wherever the game simulates AI: solo play or the lobby host. Joining players stay idle.
-- Investigation notes and failed approaches: README.md and docs/.

local function log(s) print("[RescueProbe] "..tostring(s).."\n") end
-- Verbose test logging. Set to false for a release build: only key events are logged then.
local DEBUG=true
local function dbg(s) if DEBUG then log("debug "..tostring(s)) end end
local function valid(a) return a and a:IsValid() end
local function safe(fn)
    local ok, result = pcall(fn)
    if not ok then log("error: "..tostring(result)) end
    return ok and result
end
-- Run fn on the game thread after ms. Scheduling from the async thread once raced the Lua registry
-- ("Ref was not function") and silently killed the watcher, so prefer the game-thread timer.
local function later(ms,fn)
    if ExecuteInGameThreadWithDelay and pcall(ExecuteInGameThreadWithDelay,ms,function() safe(fn) end) then return end
    ExecuteWithDelay(ms,function() ExecuteInGameThread(function() safe(fn) end) end)
end
local function id(a)
    return valid(a) and a:GetFName():ToString() or "-"
end
-- UE4SS IsValid can be true for a destroyed object whose name reads None.
local function namedObject(obj)
    local name=id(obj)
    return name~="-" and name~="None" and name~=""
end
-- One-line AI state for debug logs.
local function brain(a)
    if not DEBUG then return "" end
    local ok,s=pcall(function()
        local c=a:GetController()
        if not valid(c) then return "controller=-" end
        local q="?"
        pcall(function() q=c:GetActivityQueueAsString():ToString() end)
        return ("controller=%s stop=%s combat=%s current=%s move=%s queue=[%s] surrender=%s arrest=%s weapon=%s"):format(
            id(c),tostring(c.bStopDecisionMaking),id(c.CombatActivity),id(c.CurrentActivity),
            tostring(c:GetMoveStatus()),q,tostring(a:IsSurrendered()),tostring(a:IsArrested()),id(a:GetEquippedWeapon()))
    end)
    return ok and s or "state error"
end
local function distance(a,b)
    local x,y = a:K2_GetActorLocation(), b:K2_GetActorLocation()
    return math.sqrt((x.X-y.X)^2+(x.Y-y.Y)^2+(x.Z-y.Z)^2)
end
-- Copy coordinates out of temporary engine structs before they go away.
local function point(v)
    return {X=v.X,Y=v.Y,Z=v.Z}
end
local function navSystem()
    local nav=StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1")
    return valid(nav) and nav or nil
end
-- Pathfinding fails from the capsule centre (about 83 cm above the floor); project onto the navmesh.
local function project(nav,a,v,ext)
    local ok,out=pcall(function()
        local o={}
        if nav:K2_ProjectPointToNavigation(a,v,o,nil,nil,ext or {X=50,Y=50,Z=250}) and o.X then return point(o) end
    end)
    return ok and out or nil
end

-- The one release currently being followed.
local current

-- Weapon events for the followed suspect only.
local function observe(event)
    safe(function()
        RegisterHook("/Script/ReadyOrNot.ReadyOrNotCharacter:"..event,function(context,arg)
            safe(function()
                local a=context:get()
                if not current or not valid(a) or id(a)~=current.actor then return end
                if event=="OnEquippedWeaponFire" then
                    if not current.fired then log("fired "..current.actor) end
                    current.fired=true
                else
                    current.armed=true
                    log("equipped "..current.actor.." "..id(arg:get()))
                end
            end)
        end)
    end)
end
observe("OnItemEquipped")
observe("OnEquippedWeaponFire")

-- No cutting animation yet: hide the zip cuffs attached to the released suspect.
local function hideCuffs(a)
    local prim=StaticFindObject("/Script/Engine.PrimitiveComponent")
    local hidden=0
    local function hide(actor,all)
        for _,entry in ipairs(actor:K2_GetComponentsByClass(prim) or {}) do
            local c=entry.get and entry:get() or entry
            if valid(c) and c:IsVisible() then
                local label=id(c):lower()
                if c:IsA("/Script/Engine.StaticMeshComponent") then label=label.." "..id(c.StaticMesh):lower() end
                if c:IsA("/Script/Engine.SkeletalMeshComponent") then label=label.." "..id(c:GetSkeletalMeshAsset()):lower() end
                if all or label:find("zipcuff") or label:find("ziptie") then
                    c:SetVisibility(false,false)
                    hidden=hidden+1
                end
            end
        end
    end
    safe(function() hide(a,false) end)
    safe(function()
        local attached={}
        a:GetAttachedActors(attached,true,true)
        for _,entry in pairs(attached) do
            local child=entry.get and entry:get() or entry
            -- The cuffs are a plain StaticMeshActor; only its mesh (SM_Device_Zipcuffs) names them.
            if valid(child) then hide(child,id(child):lower():find("zipcuff")~=nil) end
        end
    end)
    safe(function()
        for _,c in ipairs(FindAllOf("PlacedZipcuffs") or {}) do
            local parent=valid(c) and c:GetAttachParentActor()
            if valid(parent) and parent:GetAddress()==a:GetAddress() then hide(c,true) end
        end
    end)
    return hidden
end

-- Pick a reachable spot away from a threat: long arcs first, then short ones, then random points.
local function plan(a,threat)
    local nav=navSystem()
    if not nav then return log("flee: no navigation system") end
    local start=project(nav,a,point(a:K2_GetActorLocation()))
    if not start then return log("flee: suspect is off the navmesh") end
    local origin=point(threat:K2_GetActorLocation())
    local theta=math.atan(start.Y-origin.Y,start.X-origin.X)
    local best,score=nil,0
    local function consider(dest)
        local raw=dest
        dest=project(nav,a,dest)
        if not dest then return dbg(("flee reject off navmesh %.0f,%.0f"):format(raw.X,raw.Y)) end
        local path=nav:FindPathToLocationSynchronously(a,start,dest,a,nil)
        if not valid(path) then return end
        -- Read the TArray length only; never probe past the end or use ipairs on it.
        local points=path.PathPoints
        local count=#points
        if count<2 or count>32 then return dbg("flee reject points="..count) end
        local pts={}
        for i=1,count do pts[i]=point(points[i]) end
        local tail=pts[#pts]
        local dx,dy=tail.X-start.X,tail.Y-start.Y
        local gain=dx*math.cos(theta)+dy*math.sin(theta)
        local reach=math.sqrt(dx*dx+dy*dy)
        if gain<0 or reach<=160 then return dbg(("flee reject gain=%.0f reach=%.0f"):format(gain,reach)) end
        if reach+gain>score then best,score=pts,reach+gain end
    end
    for _,angle in ipairs({0,0.72,-0.72,1.45,-1.45}) do
        consider({X=start.X+650*math.cos(theta+angle),Y=start.Y+650*math.sin(theta+angle),Z=start.Z})
        if score>1100 then break end
    end
    if not best then
        for _,angle in ipairs({0,1.1,-1.1}) do
            consider({X=start.X+280*math.cos(theta+angle),Y=start.Y+280*math.sin(theta+angle),Z=start.Z})
        end
    end
    if not best then
        safe(function()
            for _=1,5 do
                local pos={}
                if nav:K2_GetRandomReachablePointInRadius(a,start,pos,850,nil,nil) and pos.X then consider(point(pos)) end
            end
        end)
    end
    log("flee path points="..tostring(best and #best or 0))
    return best
end

-- Bounded steering along a verified route when MoveToLocation refuses. Never teleports.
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
            if index>#pts then return dbg("steering reached destination") end
        else
            a:AddMovementInput({X=dx/length,Y=dy/length,Z=0},1,false)
        end
        steps=steps+1
        if steps%25==0 then
            if (here.X-previous.X)^2+(here.Y-previous.Y)^2<25 then stalled=stalled+1 else stalled=0 end
            previous=point(here)
        end
        if steps>=240 or stalled>=3 then return dbg("steering stopped steps="..steps) end
        later(20,advance)
    end
    dbg("steering started")
    advance()
end

-- Hand the game's own PickupItemActivity the nearest real weapon on the floor with no owner.
-- The suspect walks over and equips that same object; nothing is spawned or assigned.
local function givePickup(a,radius)
    local gun,best=nil,radius
    for _,w in ipairs(FindAllOf("BaseWeapon") or {}) do
        if valid(w) and not w:IsActorBeingDestroyed() and not valid(w:GetOwner()) then
            local r=distance(a,w)
            if r<best then gun,best=w,r end
        end
    end
    if not gun then dbg("pickup: no unowned weapon within "..math.floor(radius/100).."m") return nil,"none" end
    local mgr=FindFirstOf("ActivityManager")
    local cls=StaticFindObject("/Script/ReadyOrNot.PickupItemActivity")
    if not valid(mgr) or not valid(cls) then return log("pickup: no activity manager") end
    local act=mgr:CreateActivity(a:GetController(),cls,FText("Pick up weapon"),0)
    if not valid(act) then return log("pickup: CreateActivity returned nothing") end
    act.PickupItem=gun
    safe(function() act.SearchRadius=math.max(act.SearchRadius or 0,best+200) end)
    safe(function() act:SetLocation(gun:K2_GetActorLocation(),true,{X=50,Y=50,Z=250}) end)
    local given=mgr:GiveActivityTo(act,a,true,false)
    log(("pickup %s -> %s at %.0fcm given=%s"):format(id(a),id(gun),best,tostring(given)))
    if given then return gun end
    return nil,"refused"
end

-- Cuffing leaves some controllers with perception switched off.
local function senses(a)
    safe(function()
        local c=a:GetController()
        if c.bDisableSensePerception then c.bDisableSensePerception=false end
    end)
end

-- Cuffing destroys the controller's SuspectCombatActivity and the game never rebuilds it.
-- UnPossess + Possess with the same controller makes the game build a fresh, initialised one.
-- Never construct, cache or re-add combat activities by hand: that hung or crashed the game.
local function rebind(a)
    local c=a:GetController()
    if not valid(c) or c:IsActorBeingDestroyed() then return "no controller" end
    if namedObject(c.CombatActivity) then return "already active" end
    if a:IsArrested() or a:IsBeingArrested() or a:IsSurrendered() or a:IsExitingSurrender()
        or a.bPickingUpWeapon or a.bIsFakeSurrender or not a:IsActiveForMovement() then return "busy" end
    dbg("rebind before "..brain(a))
    c:UnPossess()
    if valid(a) and not valid(a:GetController()) and valid(c) and not c:IsActorBeingDestroyed() then
        c:Possess(a)
    end
    dbg("rebind after "..brain(a))
    local now=valid(a) and a:GetController()
    if not valid(now) then return "controller missing" end
    return namedObject(now.CombatActivity) and "restored" or "no combat"
end

-- After a pickup, make sure the combat activity is there; wait out short busy spells.
local function engage(a,trial)
    senses(a)
    local function attempt(n)
        if current~=trial or not valid(a) or id(a)~=trial.actor then return end
        local result=rebind(a)
        if result=="busy" and n<6 then return later(500,function() attempt(n+1) end) end
        log("combat after pickup "..trial.actor.." "..result)
    end
    later(1200,function() attempt(1) end)
end

-- Every three seconds after the stand-up: rebuild combat, then pick up a weapon or flee.
local function step(a,trial,d)
    dbg(("step %s moved=%.0fcm pickup=%s rebound=%s decided=%s steering=%s %s"):format(trial.actor,d,
        tostring(trial.pickup),tostring(trial.rebound),tostring(trial.decided),tostring(trial.steering),brain(a)))
    if trial.armed or trial.fired or not valid(trial.pawn) then return end
    if a:IsArrested() or a:IsBeingArrested() or a:IsSurrendered() or a:IsExitingSurrender()
        or a.bIsFakeSurrender or a.bPickingUpWeapon or a.bDrawingWeapon or valid(a:GetEquippedItem()) then return end
    local ai=a:GetController()
    if not valid(ai) then return end
    if a.bMovementLocked then a:UnlockMovement() end
    if trial.pickup then
        -- GiveActivityTo can return true while the activity never runs; check progress and retry.
        local gun=trial.gun
        if not valid(gun) or valid(gun:GetOwner()) then return dbg("pickup: weapon taken") end
        local r=distance(a,gun)
        if r<trial.gunStart-50 then trial.gunStart=r return dbg("pickup progressing") end
        -- Never replace a pickup activity that is still running: re-giving it restarts the pickup.
        -- Allow it about six seconds before trying again.
        local running=id(ai.CurrentActivity):find("PickupItemActivity",1,true)~=nil
        trial.waits=(trial.waits or 0)+1
        if running and trial.waits<3 then return dbg(("pickup running at %.0fcm"):format(r)) end
        trial.waits=0
        if trial.tries<3 then
            trial.tries=trial.tries+1
            local g=givePickup(a,1200)
            if g then trial.gun,trial.gunStart=g,distance(a,g) return end
        end
        log("pickup stalled; fleeing instead")
        trial.pickup=false
    end
    if trial.steering then return end
    if not trial.rebound then
        local result=rebind(a)
        if result=="busy" then return end
        trial.rebound=true
        log("combat after release "..trial.actor.." "..result)
        if result=="restored" then return end
    end
    if not trial.decided then
        senses(a)
        local g,why=givePickup(a,1200)
        if g then
            trial.decided=true
            trial.pickup,trial.gun,trial.tries,trial.gunStart=true,g,1,distance(a,g)
            return
        end
        -- Right after the rebind the game sometimes refuses the activity; ask again on the next step.
        if why=="refused" and (trial.refused or 0)<2 then
            trial.refused=(trial.refused or 0)+1
            return
        end
        trial.decided=true
        log(why=="refused" and "pickup refused by the game; fleeing" or "no loose weapon within 12m; fleeing")
    end
    -- Flee only from a standstill near the release point; native movement already counts as leaving.
    if ai:GetMoveStatus()~=0 or d>100 then return end
    -- Run from the player; while the host spectates, run from the helper's spot instead of the camera.
    local threat=trial.pawn
    if valid(trial.helper) and not threat:IsA("/Script/ReadyOrNot.PlayerCharacter") then threat=trial.helper end
    local pts=plan(a,threat)
    if not pts then return end
    local result=ai:MoveToLocation(pts[#pts],50,true,true,false,false,nil,true)
    log("fleeing, move result="..tostring(result))
    if result==0 then
        trial.steering=true
        steer(a,trial,pts)
    end
end

-- Follow the released suspect for 30 seconds at 10 Hz.
local function follow(a,trial)
    local start=a:K2_GetActorLocation()
    local peak=0
    local function sample(n)
        if current~=trial then return end
        if not valid(a) or id(a)~=trial.actor then current=nil return end
        local p=a:K2_GetActorLocation()
        local d=math.sqrt((p.X-start.X)^2+(p.Y-start.Y)^2)
        peak=math.max(peak,d)
        local equipped=id(a:GetEquippedWeapon())
        if equipped~="-" then trial.armed=true end
        if DEBUG and (n%20==0 or equipped~=trial.last) then
            dbg(("follow %s tick=%d moved=%.0fcm item=%s pickingUp=%s %s"):format(trial.actor,n,d,
                id(a:GetEquippedItem()),tostring(a.bPickingUpWeapon),brain(a)))
        end
        trial.last=equipped
        if trial.pickup and equipped~="-" and not a.bPickingUpWeapon and not trial.engaged then
            trial.engaged=true
            log("picked up "..equipped)
            engage(a,trial)
        end
        if a:IsBeingArrested() or a:IsArrested() or (n>=10 and a:IsSurrendered()) then trial.interrupted=true end
        if not trial.interrupted and n%30==20 and n<=200 then safe(function() step(a,trial,d) end) end
        if n>=300 or a:IsArrested() then
            log(("done %s moved=%.0fcm armed=%s fired=%s surrendered=%s"):format(trial.actor,peak,
                tostring(trial.armed),tostring(trial.fired),tostring(a:IsSurrendered())))
            current=nil
            return
        end
        later(100,function() sample(n+1) end)
    end
    sample(0)
end

-- Stand a surrendered, cuffed suspect up with the Default exit (never Gun or Knife).
local function release(target,helper,pawn)
    if current then return log("another release in progress") end
    if target.bArrestComplete~=true or target.bArrestedAsRagdoll or target:IsBeingArrested() then
        return log("unsupported arrest state")
    end
    if not target:IsSurrendered() or valid(target:GetEquippedWeapon()) or valid(target:GetEquippedItem())
        or target.bIsFakeSurrender then return log("requires an empty-handed surrendered suspect") end
    if not valid(target:GetController()) then return log("no AI controller") end
    dbg("release before "..brain(target))
    local trial={actor=id(target),pawn=pawn,helper=helper,armed=false,fired=false,target=target}
    current=trial
    target.bArrestComplete=false
    if target:IsArrested() then
        target.bArrestComplete=true
        current=nil
        return log("still arrested; flag restored")
    end
    local ok,accepted=pcall(function()
        return target:SurrenderExit(1,(helper or pawn):K2_GetActorLocation()) -- 1 = ESurrenderExitType::Default
    end)
    if not ok or not accepted then
        if target:IsSurrendered() then target.bArrestComplete=true end
        current=nil
        return log("exit rejected "..id(target).." canExit="..tostring(select(2,pcall(function() return target:CanExitSurrender() end))))
    end
    local hidden=safe(function() return hideCuffs(target) end) or 0
    log(("released %s by %s, cuff parts hidden=%d"):format(trial.actor,helper and id(helper) or "player",hidden))
    follow(target,trial)
end

local function hostPawn()
    for _,pc in ipairs(FindAllOf("PlayerController") or {}) do
        if valid(pc) and pc:IsLocalPlayerController() then
            local p=pc:K2_GetPawn()
            if valid(p) and p:HasAuthority() then return p end
        end
    end
end

-- Shift+F8 (testing): release the nearest cuffed suspect within 3 m yourself, skipping the ally step.
RegisterKeyBind(Key.F8,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local pawn=hostPawn()
            if not pawn then return log("manual release runs on the host only") end
            local target,best=nil,300
            for _,a in ipairs(FindAllOf("SuspectCharacter") or {}) do
                if valid(a) and a:IsArrested() and not a:IsArrestedAndDead() and not a:IsArrestedAndIncapacitated() then
                    local r=distance(a,pawn)
                    if r<best then target,best=a,r end
                end
            end
            if not target then return log("no conscious cuffed suspect within 3m") end
            release(target,nil,pawn)
        end)
    end)
end)

-- Ally rescue: one attempt at a time, ticking every 500 ms.
-- hold: half-second ticks the helper stands by the prisoner (no cutting animation yet), AI paused.
-- radius: search range; hear: range where a reachable ally counts even unseen; walk: ticks allowed to arrive.
local rescue={on=true,tick=0,cool={},radius=2500,hear=1500,walk=60,reach=150,guard=1000,hold=4}
local function captured(a)
    if not valid(a) or a:IsActorBeingDestroyed() or not a:IsArrested() or not a.bArrestComplete
        or a:IsBeingArrested() or a:IsArrestedAndDead() or a:IsArrestedAndIncapacitated()
        or a.bArrestedAsRagdoll or not a:IsSurrendered() or a.bIsFakeSurrender
        or valid(a:GetEquippedItem()) or not valid(a:GetController()) then return false end
    return not valid(a:GetAttachParentActor())
end
-- Why a suspect cannot help right now, or nil when he can.
local function busy(a)
    if not valid(a) or a:IsActorBeingDestroyed() then return "gone" end
    if a:IsArrested() or a:IsBeingArrested() then return "arrested" end
    if a:IsSurrendered() or a:IsExitingSurrender() then return "surrendered" end
    if a.bPickingUpWeapon then return "picking up" end
    if a.bIsFleeing then return "fleeing" end
    if a:IsPlayingDead() or a:IsPlayingStunAnimation() then return "stunned" end
    if a:IsTakingHostage() then return "hostage" end
    if not a:IsActiveForMovement() or a.bMovementLocked then return "cannot move" end
    local c=a:GetController()
    if not valid(c) then return "no controller" end
    if id(c.CurrentActivity):find("CombatActivity",1,true) then return "in combat" end
end
local function available(a) return busy(a)==nil end
-- Any officer within 10 m of either suspect who the helper can see calls the attempt off.
local function guarded(h,t,guards)
    for _,g in ipairs(guards) do
        if valid(g) and (distance(h,g)<=rescue.guard or distance(t,g)<=rescue.guard)
            and h:HasLineOfSightToCharacter(g) then return true end
    end
    return false
end
-- MoveToLocation reports success for a target on another floor and stops short. Require a complete
-- path that ends within reach of the prisoner and level with him.
local function rescuePath(h,t)
    local nav=navSystem()
    if not nav then return nil,"no nav" end
    local ext={X=75,Y=75,Z=250}
    local from=project(nav,h,point(h:K2_GetActorLocation()),ext)
    local to=project(nav,h,point(t:K2_GetActorLocation()),ext)
    if not from or not to then return nil,"off navmesh" end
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
    if not dest then log("ally unreachable: "..why) return false end
    local result=h:GetController():MoveToLocation(dest,65,true,true,false,false,nil,false)
    dbg("ally route result="..tostring(result))
    return result==2 or result==1
end
local function cancelRescue(reason)
    local j=rescue.job
    rescue.job=nil
    if not j then return end
    rescue.cool[j.key]=rescue.tick+24
    if j.frozen and valid(j.frozen) then j.frozen.bStopDecisionMaking=false end
    log("ally "..j.key.." "..reason)
end
local function startRescue(suspects,guards)
    local best,chosen,why=rescue.radius+1,nil,"no eligible prisoner"
    local notes={}
    for _,t in ipairs(suspects) do
        if captured(t) then
            why="no available ally within "..math.floor(rescue.radius/100).."m"
            for _,h in ipairs(suspects) do
                if h~=t and valid(h) then
                    local d=distance(h,t)
                    local reason=d>rescue.radius and "too far" or busy(h)
                    if reason and DEBUG then notes[#notes+1]=("%s %.0fm %s"):format(id(h),d/100,reason) end
                    if d<best and not reason then
                        -- IsSameFaction is not checked: it returned false for suspects on the same team.
                        local key=id(h).." -> "..id(t)
                        -- Beyond hearing range the helper must see the prisoner; closer, a full path is enough.
                        local seen=h:HasLineOfSightToCharacter(t)
                        if (rescue.cool[key] or 0)>rescue.tick then why="cooldown "..key
                        elseif not seen and d>rescue.hear then why="no sight "..key
                        elseif guarded(h,t,guards) then why="visible police "..key
                        elseif (d>rescue.reach or not seen) and not rescuePath(h,t) then
                            why="no path "..key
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
        log(("ally %s selected at %.0fcm"):format(chosen.key,best))
    elseif DEBUG and (why~=rescue.why or rescue.tick%20==0) then
        rescue.why=why
        dbg("ally idle: "..why..(#notes>0 and " | others: "..table.concat(notes,", ") or ""))
    end
end
local function rescueTick()
    rescue.tick=rescue.tick+1
    local p=hostPawn()
    if not p then
        rescue.gap=(rescue.gap or 0)+1
        if rescue.gap>6 then cancelRescue("no host pawn") end
        return
    end
    rescue.gap=0
    -- A new playable pawn (next mission) turns rescue back on; spectating keeps the toggle.
    if id(p)~=rescue.pawn then
        if p:IsA("/Script/ReadyOrNot.PlayerCharacter") then
            cancelRescue("new player")
            rescue.on=true
            rescue.cool={}
        end
        rescue.pawn=id(p)
        dbg("ally session "..rescue.pawn.." enabled="..tostring(rescue.on))
    end
    if not rescue.on then return end
    if current and current.helper then current.pawn=p end
    if current then return cancelRescue("release in progress") end
    local suspects=FindAllOf("SuspectCharacter") or {}
    local guards={}
    for _,g in ipairs(FindAllOf("PlayerCharacter") or {}) do guards[#guards+1]=g end
    for _,g in ipairs(FindAllOf("SWATCharacter") or {}) do guards[#guards+1]=g end
    if not rescue.job then startRescue(suspects,guards) end
    local j=rescue.job
    if not j then return end
    local h,t
    for _,a in ipairs(suspects) do
        if id(a)==j.h then h=a elseif id(a)==j.t then t=a end
    end
    if not h or not t then return cancelRescue("gone") end
    if not captured(t) then return cancelRescue("prisoner no longer cuffed") end
    local reason=busy(h)
    if reason then return cancelRescue("helper "..reason) end
    if guarded(h,t,guards) then return cancelRescue("police") end
    local pos=t:K2_GetActorLocation()
    -- Someone carried or shoved the prisoner away: the walk target is stale, so start over.
    local shift=math.sqrt((pos.X-j.origin.X)^2+(pos.Y-j.origin.Y)^2+(pos.Z-j.origin.Z)^2)
    -- A cuffed suspect settles up to about a metre on his own (91 cm with no officer within 11 m).
    if shift>150 then
        local near,who=1e9,"-"
        for _,g in ipairs(guards) do
            if valid(g) then local r=distance(t,g) if r<near then near,who=r,id(g) end end
        end
        return cancelRescue(("prisoner moved %.0fcm (dz=%.0fcm), nearest officer %s at %.0fcm"):format(
            shift,pos.Z-j.origin.Z,who,near))
    end
    if distance(h,t)>rescue.radius or rescue.tick-j.start>rescue.walk then return cancelRescue("timeout or distance") end
    -- No sight check once they are side by side: the eye trace failed at 1.6 m with nothing between them.
    local hp=h:K2_GetActorLocation()
    local horizontal=math.sqrt((hp.X-pos.X)^2+(hp.Y-pos.Y)^2)
    if (rescue.tick-j.start)%4==0 then
        dbg(("ally approach %.0fcm dz=%.0fcm held=%d helper %s"):format(horizontal,hp.Z-pos.Z,j.held,brain(h)))
    end
    if horizontal>rescue.reach+(j.held>0 and 60 or 0) or math.abs(hp.Z-pos.Z)>110 then
        if j.held>0 then return cancelRescue("moved apart") end
        local hc=h:GetController()
        if not j.frozen then
            -- His own Regroup/TakeCover/MoveTo activities kept walking helpers away and the walk timed
            -- out. Pause his decisions from the first step; cancelRescue always restores them.
            hc.bStopDecisionMaking=true
            j.frozen=hc
        end
        -- A paused controller still finishes its current activity. If that drags him 1.5 m further
        -- than his best distance, stop it and send him again.
        local now=distance(h,t)
        j.closest=math.min(j.closest or now,now)
        local drifting=j.sent and rescue.tick-j.sent>=2 and now>j.closest+150
        if not j.sent or drifting or (rescue.tick-j.sent>=6 and hc:GetMoveStatus()==0) then
            if drifting then
                safe(function() hc:StopMovement() end)
                dbg(("ally %s drifting %.0fcm past closest; re-sending"):format(j.key,now-j.closest))
                j.closest=now
            end
            if not rescueMove(h,t) then return cancelRescue("unreachable") end
            j.sent=rescue.tick
        end
        return
    end
    if j.held==0 then
        local hc=h:GetController()
        safe(function() hc:StopMovement() end)
        hc.bStopDecisionMaking=true
        j.frozen=hc
        log("ally "..j.key.." assisting")
    end
    -- Pausing decisions does not end the current activity (TakeCover kept walking him off), so
    -- stop his movement again on every tick of the assist.
    if j.held>0 then safe(function() h:GetController():StopMovement() end) end
    j.held=j.held+1
    if j.held<=rescue.hold then return end
    cancelRescue("releasing")
    release(t,h,p)
end

-- Shift+F3: toggle ally rescue for this mission.
RegisterKeyBind(Key.F3,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local p=hostPawn()
            if not p then return log("ally rescue runs on the host only") end
            rescue.pawn=id(p)
            rescue.on=not rescue.on
            if not rescue.on then cancelRescue("toggled off") end
            log("ally rescue "..(rescue.on and "ON" or "OFF"))
        end)
    end)
end)

local function loop()
    local ok,err=pcall(rescueTick)
    if not ok then
        rescue.on=false
        cancelRescue("error")
        log("ally rescue disabled: "..tostring(err))
    end
    later(500,loop)
end
later(5000,loop)

log("ready: ally rescue ON (Shift+F3 toggles), Shift+F8 manual release, debug log "..(DEBUG and "ON" or "OFF"))
