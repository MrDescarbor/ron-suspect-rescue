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

local function snapshot(a,ms,full)
    log(("%dms %s arrest=%s surrender=%s draw=%s pickup=%s fake=%s equipped=%s item=%s"):format(
        ms,id(a),tostring(a:IsArrested()),tostring(a:IsSurrendered()),tostring(a.bDrawingWeapon),
        tostring(a.bPickingUpWeapon),tostring(a.bIsFakeSurrender),id(a:GetEquippedWeapon()),id(a:GetEquippedItem())))
    if full then custody(a) nearby(a) end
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

local function retreat(a,trial,n,d)
    if n~=20 and n~=50 and n~=80 then return end
    if trial.armed or trial.fired or d>100 or not valid(trial.pawn) then return end
    if a:IsArrested() or a:IsBeingArrested() or a:IsSurrendered() or a:IsExitingSurrender()
        or a.bIsFakeSurrender or a.bPickingUpWeapon or a.bDrawingWeapon or valid(a:GetEquippedItem()) then return end
    local ai=a:GetController()
    if not valid(ai) or not ai:IsA("/Script/ReadyOrNot.SuspectController") then return end
    if a.bMovementLocked then
        log("unlocking movement after surrender exit")
        a:UnlockMovement()
    end
    local status=ai:GetMoveStatus()
    log("route check status="..tostring(status).." active="..tostring(a:IsActiveForMovement()))
    if status~=0 then return end
    local dest=a:K2_GetActorLocation()
    local player=trial.pawn:K2_GetActorLocation()
    local angle=math.atan(dest.Y-player.Y,dest.X-player.X)
    if n==50 then angle=angle+1.15 elseif n==80 then angle=angle-1.15 end
    dest.X=dest.X+600*math.cos(angle)
    dest.Y=dest.Y+600*math.sin(angle)
    log("route requested tick="..n)
    local result=ai:MoveToLocation(dest,60,true,true,true,false,nil,true)
    log("route result="..tostring(result))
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
        if n<10 or n%10==0 or a:IsArrested() or equipped~=trial.last then
            log(("motion %s tick=%d displacement=%.0fcm peak=%.0fcm weapon=%s item=%s fake=%s pickup=%s surrender=%s arrest=%s controller=%s"):format(
                trial.actor,n,d,peak,equipped,id(a:GetEquippedItem()),tostring(a.bIsFakeSurrender),
                tostring(a.bPickingUpWeapon),tostring(a:IsSurrendered()),tostring(a:IsArrested()),id(a:GetController())))
        end
        trial.last=equipped
        if a:IsBeingArrested() or a:IsArrested() or (n>=10 and a:IsSurrendered()) then trial.interrupted=true end
        if not trial.interrupted then safe(function() retreat(a,trial,n,d) end) end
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
        if enums.ESurrenderExitType[0]~="ESurrenderExitType::None" then return log("None unavailable") end
        if not target:IsSurrendered() or valid(target:GetEquippedWeapon()) or valid(target:GetEquippedItem())
            or target.bIsFakeSurrender then return log("requires an empty-handed surrendered suspect") end
        if not valid(target:GetController()) then return log("no AI controller") end
    end
    local trial={actor=id(target),number=sequence,weapons=indexWeapons(),pawn=pawn,armed=false,fired=false}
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
        return target:SurrenderExit(0,pawn:K2_GetActorLocation())
    end)
    if not ok or not accepted then
        if target:IsSurrendered() then target.bArrestComplete=true end
        current=nil
        return log("exit rejected "..tostring(accepted).." arrest="..tostring(target:IsArrested()))
    end
    log("unarmed None exit accepted lock="..tostring(target.bMovementLocked))
    watchMovement(target,trial)
end
local function bind(key,release,preserve)
    RegisterKeyBind(key,{ModifierKey.SHIFT},function()
        ExecuteInGameThread(function() safe(function() run(release,preserve) end) end)
    end)
end
bind(Key.F5,true,true)
bind(Key.F7,false)
bind(Key.F8,true,false)
log("unarmed ready: Shift+F5 preserve surrender, Shift+F7 inspect, Shift+F8 unarmed release")
