-- Single-player unarmed release and re-arrest diagnostics.
local function log(s) print("[RescueProbe] "..tostring(s).."\n") end
local function valid(a) return a and a:IsValid() end
local function safe(fn)
    local ok, result = pcall(fn)
    if not ok then log("error: "..tostring(result)) end
    return ok and result
end
local function id(a)
    return valid(a) and a:GetFName():ToString() or "-"
end
local function distance(a,b)
    local x,y = a:K2_GetActorLocation(), b:K2_GetActorLocation()
    return math.sqrt((x.X-y.X)^2+(x.Y-y.Y)^2+(x.Z-y.Z)^2)
end

local enums = {}
for _,name in ipairs({"ESurrenderExitType","EEvidenceActorState"}) do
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
            ExecuteWithDelay(250,function()
                ExecuteInGameThread(function()
                    if current==trial and valid(trial.pawn) then safe(function() sample(n+1) end) end
                end)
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
        ExecuteWithDelay(20,function()
            ExecuteInGameThread(function() safe(advance) end)
        end)
    end
    log("steering started")
    advance()
end

local function retreat(a,trial,n,d)
    if n~=20 and n~=50 and n~=80 then return end
    log(("route gate tick=%d armed=%s fired=%s validPlayer=%s distance=%.0f busy=%s exiting=%s drawing=%s lock=%s"):format(
        n,tostring(trial.armed),tostring(trial.fired),tostring(valid(trial.pawn)),d,
        tostring(a:IsBeingArrested()),tostring(a:IsExitingSurrender()),tostring(a.bDrawingWeapon),tostring(a.bMovementLocked)))
    if trial.armed or trial.fired or d>100 or not valid(trial.pawn) then return end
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
    if status~=0 or trial.steering then return end
    local pts=plan(a,trial.pawn)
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
            return ExecuteWithDelay(100,function()
                ExecuteInGameThread(function() safe(function() sample(n+1) end) end)
            end)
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
        ExecuteWithDelay(100,function()
            ExecuteInGameThread(function() safe(function() sample(n+1) end) end)
        end)
    end
    sample(0)
end

local function run(release,preserve)
    local pc
    for _,p in ipairs(FindAllOf("PlayerController") or {}) do
        if p:IsLocalPlayerController() then pc=p end
    end
    if not valid(pc) then return log("no player") end
    local pawn=pc:K2_GetPawn()
    if not valid(pawn) or not pawn:HasAuthority() then return log("no authority") end
    local gs=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if not gs:IsStandalone(pawn) then return log("offline only") end
    local target,d=nil,300
    for _,a in ipairs(FindAllOf("SuspectCharacter") or {}) do
        if valid(a) and a:IsArrested() and not a:IsArrestedAndDead() and not a:IsArrestedAndIncapacitated() then
            local r=distance(a,pawn)
            if r<d then target,d=a,r end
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
    local trial={actor=id(target),number=sequence,weapons=indexWeapons(),pawn=pawn,armed=false,fired=false}
    released=nil
    current=trial
    target.bArrestComplete=false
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
        if not target:CanExitSurrender() then return false end
        return target:SurrenderExit(1,pawn:K2_GetActorLocation())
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
            ExecuteWithDelay(3000,function()
                ExecuteInGameThread(function()
                    if valid(target) then
                        safe(function() snapshot(target,3000,false) end)
                        safe(function() inspectCuffs(target,false) end)
                    end
                end)
            end)
        end)
    end)
end)
RegisterKeyBind(Key.F4,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local t=released
            if not t or not valid(t.pawn) or not valid(t.target) then return log("no released suspect") end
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
                ExecuteWithDelay(1250,function()
                    ExecuteInGameThread(function() safe(function() request(attempt+1) end) end)
                end)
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
local picking={}
local function watchPickups()
    safe(function()
        local seen={}
        for _,a in ipairs(FindAllOf("SuspectCharacter") or {}) do
            if valid(a) then
                local key=id(a)
                seen[key]=true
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
        for key in pairs(picking) do if not seen[key] then picking[key]=nil end end
    end)
    ExecuteWithDelay(250,function() ExecuteInGameThread(watchPickups) end)
end
ExecuteWithDelay(5000,function() ExecuteInGameThread(watchPickups) end)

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

-- Shift+F10: clear bStopDecisionMaking so the native decision loop can run again.
RegisterKeyBind(Key.F10,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local a,t=releasedTarget("resume AI")
            if not a then return end
            local c=a:GetController()
            brain(a,"resume before")
            c.bStopDecisionMaking=false
            brain(a,"resume after")
            observeNative(a,t,"resume AI")
        end)
    end)
end)

-- Shift+F11: give the native PickupItemActivity for the nearest real, unowned weapon on the floor.
RegisterKeyBind(Key.F11,{ModifierKey.SHIFT},function()
    ExecuteInGameThread(function()
        safe(function()
            local a,t=releasedTarget("pickup activity")
            if not a then return end
            if valid(a:GetEquippedWeapon()) then return log("pickup activity: suspect already holds a weapon") end
            local gun,best=nil,1500
            for _,w in ipairs(FindAllOf("BaseWeapon") or {}) do
                if valid(w) and not w:IsActorBeingDestroyed() and not valid(w:GetOwner()) then
                    local r=distance(a,w)
                    if r<best then gun,best=w,r end
                end
            end
            if not gun then return log("pickup activity: no unowned weapon within 15m") end
            local mgr=FindFirstOf("ActivityManager")
            local cls=StaticFindObject("/Script/ReadyOrNot.PickupItemActivity")
            if not valid(mgr) or not valid(cls) then return log("pickup activity: manager="..id(mgr).." class="..id(cls)) end
            local c=a:GetController()
            brain(a,"pickup before")
            local act=mgr:CreateActivity(c,cls,FText("Pick up weapon"),0)
            if not valid(act) then return log("pickup activity: CreateActivity returned nothing") end
            act.PickupItem=gun
            safe(function() act.SearchRadius=math.max(act.SearchRadius or 0,best+200) end)
            safe(function() act:SetLocation(gun:K2_GetActorLocation(),true,{X=50,Y=50,Z=250}) end)
            local given=mgr:GiveActivityTo(act,a,true,false)
            log(("pickup activity %s target=%s@%.0fcm given=%s pickupItem=%s"):format(
                id(act),id(gun),best,tostring(given),id(act.PickupItem)))
            brain(a,"pickup after")
            observeNative(a,t,"pickup activity")
        end)
    end)
end)

log("AI experiments ready: Shift+F10 resume AI, Shift+F11 native pickup activity, Shift+F9 dump classes, pickup watcher on, Shift+F8 release, Shift+F4 recovery, Shift+F6 native free, Shift+F5 preserve surrender, Shift+F7 inspect")
