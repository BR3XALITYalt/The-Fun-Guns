AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Planet Gun Sphere"
ENT.Spawnable = false
ENT.AdminSpawnable = false
ENT.RenderGroup = RENDERGROUP_TRANSLUCENT

local STATE_FLYING = 0
local STATE_FROZEN = 1
local STATE_SHRINKING = 2

-- Gravity simulation settings. Each planet has the same gravity strength (GM).
local GRAVITY_GM = 1.8e7
local SIM_SUBSTEPS = 8
local MAX_ORBIT_SPEED = 2500
local RELEASE_RANGE_FACTOR = 1.6

local function GetPhysicsObjects(ent)
    local list = {}
    local count = ent:GetPhysicsObjectCount()
    for i = 0, count - 1 do
        local phys = ent:GetPhysicsObjectNum(i)
        if IsValid(phys) then
            list[#list + 1] = phys
        end
    end
    return list
end

-- Rough radius of a prop, used to find when it touches the planet surface.
local function GetPropRadius(ent)
    local mins = ent:OBBMins()
    local maxs = ent:OBBMaxs()
    return ((maxs.x - mins.x) + (maxs.y - mins.y) + (maxs.z - mins.z)) / 6
end

-- Store each physics part and its old damping values before we change them.
local function PreparePhysList(ent)
    local list = {}
    for _, p in ipairs(GetPhysicsObjects(ent)) do
        local linear, angular = p:GetDamping()
        list[#list + 1] = { Phys = p, Linear = linear, Angular = angular }
    end
    return list
end

if SERVER then
    function ENT:Initialize()
        self:SetModel("models/props_junk/watermelon01.mdl")
        self:SetMoveType(MOVETYPE_NONE)
        self:SetSolid(SOLID_NONE)
        self.OrbState = STATE_FLYING
        self.OrbProps = {}
        self:SetNWInt("PlanetState", STATE_FLYING)
        self:SetNWFloat("PlanetRadius", 48)
    end

    function ENT:StartPlanet(settings)
        self.Dir = settings.Dir
        self.StartPos = self:GetPos()
        self.Speed = settings.Speed
        self.EaseTime = math.max(settings.EaseTime or 1.6, 0.01)
        self.Radius = settings.Radius or 48
        -- Distance is the integral of Speed * (1 - x)^2 from 0 to EaseTime.
        self.TotalDist = self.Speed * self.EaseTime / 3
        self.PullRadius = settings.PullRadius or 700
        self.OrbitAngularSpeed = settings.OrbitAngularSpeed or 1.1
        self.FreezeDuration = settings.FreezeDuration or 20
        self.ShrinkDuration = settings.ShrinkDuration or 2
        self.BlastRadius = settings.BlastRadius or 900
        self.BlastSpeed = settings.BlastSpeed or 1500
        self.BirthTime = CurTime()
        self.LastScan = 0
        self.OrbState = STATE_FLYING
        self.OrbProps = {}
        self:SetNWInt("PlanetState", STATE_FLYING)
        self:SetNWFloat("PlanetRadius", self.Radius)
    end

    function ENT:Think()
        if not self.BirthTime then
            self:NextThink(CurTime())
            return true
        end

        if self.OrbState == STATE_FLYING then
            self:ThinkFlying()
        elseif self.OrbState == STATE_FROZEN then
            self:UpdateOrbit()
            if CurTime() - self.FreezeStart >= self.FreezeDuration then
                self:BeginShrink()
            end
        elseif self.OrbState == STATE_SHRINKING then
            self:UpdateShrink()
        end

        self:NextThink(CurTime())
        return true
    end

    function ENT:ThinkFlying()
        local now = CurTime()
        local x = math.Clamp((now - self.BirthTime) / self.EaseTime, 0, 1)
        local progress = 1 - (1 - x) ^ 3
        local targetPos = self.StartPos + self.Dir * (self.TotalDist * progress)
        local pos = self:GetPos()
        local r = self.Radius

        -- Trace only the center line, so the sphere flies freely until it reaches
        -- its stop point or a wall.
        local tr = util.TraceLine({
            start = pos,
            endpos = targetPos,
            filter = self,
            mask = MASK_SOLID_BRUSHONLY,
        })

        if tr.Hit then
            local stopPos = tr.HitPos - self.Dir * r
            if self.Dir:Dot(stopPos - pos) > 0 then
                self:SetPos(stopPos)
            end
            self:Freeze()
            return
        end

        self:SetPos(targetPos)

        if x >= 1 then
            self:Freeze()
        end
    end

    function ENT:CanOrbitProp(ent, owner)
        if not IsValid(ent) or ent == self or ent == owner then return false end
        if ent:IsPlayer() or ent:IsPlayerHolding() then return false end
        if ent:GetMoveType() ~= MOVETYPE_VPHYSICS then return false end
        local phys = ent:GetPhysicsObject()
        if not IsValid(phys) or not phys:IsMoveable() then return false end
        return true
    end

    function ENT:IsActivePlanet()
        return self.OrbState == STATE_FROZEN or self.OrbState == STATE_SHRINKING
    end

    function ENT:GetAllPlanets()
        local list = {}
        for _, orb in ipairs(ents.FindByClass("theplanetgun_orb")) do
            if IsValid(orb) and orb:IsActivePlanet() then
                list[#list + 1] = orb
            end
        end
        return list
    end

    function ENT:GetInfluencePlanets(pos)
        local list = {}
        for _, orb in ipairs(self:GetAllPlanets()) do
            local dist = orb:GetPos():Distance(pos)
            if dist <= orb.PullRadius then
                list[#list + 1] = { Orb = orb, Dist = dist }
            end
        end
        table.sort(list, function(a, b) return a.Dist < b.Dist end)
        return list
    end

    function ENT:IsTrackedElsewhere(ent)
        for _, orb in ipairs(ents.FindByClass("theplanetgun_orb")) do
            if orb ~= self and orb.OrbProps and orb.OrbProps[ent] then
                return true
            end
        end
        return false
    end

    function ENT:ScanProps()
        local center = self:GetPos()
        local owner = self:GetOwner()
        for _, ent in ipairs(ents.FindInSphere(center, self.PullRadius)) do
            if not self.OrbProps[ent] and not self:IsTrackedElsewhere(ent) and self:CanOrbitProp(ent, owner) then
                self:AddOrbitProp(ent)
            end
        end
    end

    function ENT:AddOrbitProp(ent)
        local phys = ent:GetPhysicsObject()
        if not IsValid(phys) then return end

        local planets = self:GetInfluencePlanets(ent:GetPos())
        if #planets == 0 then return end

        local data = {
            Phys = phys,
            AllPhys = PreparePhysList(ent),
        }

        for _, item in ipairs(data.AllPhys) do
            local p = item.Phys
            if IsValid(p) then
                p:Wake()
                p:EnableGravity(false)
                -- Turn off air drag and linear damping so the orbit keeps its energy.
                p:EnableDrag(false)
                p:SetDamping(0, item.Angular)
            end
        end

        -- Give the prop a starting orbit velocity around the nearest planet.
        -- After that, gravity alone decides where it goes.
        local orb = planets[1].Orb
        local diff = ent:GetPos() - orb:GetPos()
        local dist = diff:Length()
        local radial = (dist > 0.01 and diff / dist) or Vector(1, 0, 0)

        local axis = Vector(math.Rand(-0.25, 0.25), math.Rand(-0.25, 0.25), 1):GetNormalized()
        local tangent = axis:Cross(radial)
        if tangent:LengthSqr() < 0.001 then
            tangent = axis:Cross(Vector(1, 0, 0))
        end
        tangent:Normalize()

        local orbitDist = math.max(dist, (orb.Radius or 48) + 40)
        -- Aim for an orbit that reaches farther out. The ^0.5 pick gives
        -- higher weight to orbits with a far apoapsis (far side).
        local maxApo = self.PullRadius * 1.25
        local apo = orbitDist + math.max(maxApo - orbitDist, 0) * math.Rand(0, 1) ^ 0.5
        -- Speed at the near point of an ellipse with this near point and apoapsis.
        local speed = math.sqrt(GRAVITY_GM * 2 * apo / (orbitDist * (orbitDist + apo)))
        local vel = tangent * speed + radial * (speed * math.Rand(-0.03, 0.03))
        -- The orb owns the orbit path. Do not read velocity back from the engine.
        data.Pos = ent:GetPos()
        data.Vel = vel

        -- Give every physics part the velocity, so ragdolls move as one body.
        for _, item in ipairs(data.AllPhys) do
            local p = item.Phys
            if IsValid(p) then
                p:SetVelocity(vel)
            end
        end
        phys:AddAngleVelocity(Vector(math.Rand(-40, 40), math.Rand(-40, 40), math.Rand(-40, 40)))

        self.OrbProps[ent] = data
    end

    function ENT:RestorePhys(data)
        for _, item in ipairs(data.AllPhys) do
            local p = item.Phys
            if IsValid(p) then
                p:EnableGravity(true)
                p:EnableDrag(true)
                p:SetDamping(item.Linear, item.Angular)
                p:Wake()
            end
        end
    end

    function ENT:MovePhysParts(data, delta)
        for _, item in ipairs(data.AllPhys) do
            local p = item.Phys
            if IsValid(p) then
                p:Wake()
                p:SetPos(p:GetPos() + delta, true)
            end
        end
    end

    function ENT:ReleaseSingle(ent)
        local data = self.OrbProps[ent]
        self.OrbProps[ent] = nil
        if data then
            self:RestorePhys(data)
        end
    end

    function ENT:TouchesPlanet(ent, data, planets, pos)
        local propRadius = GetPropRadius(ent)
        for _, orb in ipairs(planets) do
            local orbPos = orb:GetPos()
            local orbRadius = orb:GetNWFloat("PlanetRadius", orb.Radius or 48)
            if pos:Distance(orbPos) <= orbRadius + propRadius then
                return true
            end
            -- Also check each part of multi-part props, like ragdolls.
            for _, item in ipairs(data.AllPhys) do
                local p = item.Phys
                if IsValid(p) and p:GetPos():Distance(orbPos) <= orbRadius + 4 then
                    return true
                end
            end
        end
        return false
    end

    function ENT:ExplodeProp(ent, pos)
        self.OrbProps[ent] = nil
        if not IsValid(ent) then return end
        pos = pos or ent:GetPos()
        local ed = EffectData()
        ed:SetOrigin(pos)
        ed:SetScale(1)
        util.Effect("Explosion", ed)
        sound.Play("ambient/explosions/explode_4.wav", pos, 95, 115, 1)
        ent:Remove()
    end

    function ENT:UpdateOrbit()
        local now = CurTime()
        if now - self.LastScan >= 0.5 then
            self.LastScan = now
            self:ScanProps()
        end

        local planets = self:GetAllPlanets()
        local dt = math.Clamp(FrameTime(), 0.001, 0.05)
        local h = dt / SIM_SUBSTEPS

        for ent, data in pairs(self.OrbProps) do
            local phys = IsValid(ent) and ent:GetPhysicsObject() or nil
            if not IsValid(phys) then
                self.OrbProps[ent] = nil
            else
                -- Use the orb's own orbit state, not the engine state. Engine
                -- contacts (ground, props) would otherwise bleed off speed.
                local pos = data.Pos or ent:GetPos()
                local vel = data.Vel or ent:GetVelocity()

                -- Integrate gravity from every planet in range.
                for _ = 1, SIM_SUBSTEPS do
                    local accel = Vector(0, 0, 0)
                    for _, orb in ipairs(planets) do
                        local diff = orb:GetPos() - pos
                        local dist = diff:Length()
                        if dist <= orb.PullRadius * RELEASE_RANGE_FACTOR and dist > 0.001 then
                            local rEff = math.max(dist, orb.Radius or 48)
                            accel = accel + (diff / dist) * (GRAVITY_GM / (rEff * rEff))
                        end
                    end
                    vel = vel + accel * h
                    local speed = vel:Length()
                    if speed > MAX_ORBIT_SPEED then
                        vel = vel * (MAX_ORBIT_SPEED / speed)
                    end
                    pos = pos + vel * h
                end

                data.Pos = pos
                data.Vel = vel

                local stillPulled = false
                for _, orb in ipairs(planets) do
                    if pos:DistToSqr(orb:GetPos()) <= (orb.PullRadius * RELEASE_RANGE_FACTOR) ^ 2 then
                        stillPulled = true
                        break
                    end
                end

                if not ent:IsPlayerHolding() and self:TouchesPlanet(ent, data, planets, pos) then
                    self:ExplodeProp(ent, pos)
                elseif stillPulled and not ent:IsPlayerHolding() then
                    -- Put the prop back on the simulated path if world geometry or
                    -- other props pushed it off.
                    local delta = pos - ent:GetPos()
                    if delta:LengthSqr() > 0.25 then
                        self:MovePhysParts(data, delta)
                    end
                    for _, item in ipairs(data.AllPhys) do
                        local p = item.Phys
                        if IsValid(p) then
                            p:Wake()
                            p:EnableGravity(false)
                            p:EnableDrag(false)
                            p:SetVelocity(vel)
                        end
                    end
                else
                    self:ReleaseSingle(ent)
                end
            end
        end
    end

    function ENT:Freeze()
        self.OrbState = STATE_FROZEN
        self.FreezeStart = CurTime()
        self:SetNWInt("PlanetState", STATE_FROZEN)
        self:EmitSound("Weapon_Combine.Special1")
        self:ScanProps()
    end

    function ENT:BeginShrink()
        self.OrbState = STATE_SHRINKING
        self.ShrinkStart = CurTime()
        self:SetNWInt("PlanetState", STATE_SHRINKING)
    end

    function ENT:UpdateShrink()
        self:UpdateOrbit()

        local t = math.Clamp((CurTime() - self.ShrinkStart) / self.ShrinkDuration, 0, 1)
        local smooth = t * t * (3 - 2 * t)
        local r = Lerp(smooth, self.Radius, 3)
        self:SetNWFloat("PlanetRadius", r)

        if t >= 1 then
            self:Explode()
        end
    end

    function ENT:ReleaseProps(blast)
        local center = self:GetPos()
        for ent, data in pairs(self.OrbProps) do
            if IsValid(ent) then
                self:RestorePhys(data)
                if blast then
                    local phys = ent:GetPhysicsObject()
                    if IsValid(phys) then
                        local diff = ent:GetPos() - center
                        local dir = diff:GetNormalized()
                        if dir:LengthSqr() < 0.01 then
                            dir = Vector(0, 0, 1)
                        end
                        dir = (dir + Vector(0, 0, 0.35)):GetNormalized()
                        local vel = dir * self.BlastSpeed + VectorRand() * 100
                        local spin = Vector(math.Rand(-200, 200), math.Rand(-200, 200), math.Rand(-200, 200))
                        for i = 0, ent:GetPhysicsObjectCount() - 1 do
                            local p = ent:GetPhysicsObjectNum(i)
                            if IsValid(p) then
                                p:SetVelocity(vel)
                                p:AddAngleVelocity(spin)
                            end
                        end
                    end
                end
            end
        end
        self.OrbProps = {}
    end

    function ENT:Explode()
        local center = self:GetPos()
        local owner = self:GetOwner()

        local blasted = {}
        for ent, _ in pairs(self.OrbProps) do
            blasted[ent] = true
        end
        self:ReleaseProps(true)

        -- Push other physics entities around the blast too, including ragdolls and NPCs.
        for _, ent in ipairs(ents.FindInSphere(center, self.BlastRadius)) do
            if not blasted[ent] and self:CanOrbitProp(ent, owner) then
                local diff = ent:GetPos() - center
                local dir = diff:GetNormalized()
                if dir:LengthSqr() < 0.01 then
                    dir = Vector(0, 0, 1)
                end
                dir = (dir + Vector(0, 0, 0.35)):GetNormalized()
                local vel = dir * self.BlastSpeed + VectorRand() * 100
                local spin = Vector(math.Rand(-150, 150), math.Rand(-150, 150), math.Rand(-150, 150))
                for _, p in ipairs(GetPhysicsObjects(ent)) do
                    p:Wake()
                    p:SetVelocity(vel)
                    p:AddAngleVelocity(spin)
                end
            end
        end

        local ed = EffectData()
        ed:SetOrigin(center)
        ed:SetScale(2)
        util.Effect("Explosion", ed)
        sound.Play("ambient/explosions/explode_4.wav", center, 100, 100, 1)

        self:Remove()
    end

    function ENT:OnRemove()
        -- Restore gravity if the sphere is removed before it explodes.
        self:ReleaseProps(false)
    end
end

if CLIENT then
    -- Load the jpg directly. A VMT cannot point at a jpg, so the image file is the material.
    -- noclamp lets the texture wrap around while it spins; smooth gives soft filtering.
    local planetMat = Material("theplanetgun/earth.jpg", "nocull smooth noclamp")
    local glowMat = Material("theplanetgun/glow.png", "smooth")

    local LON_STEPS = 24
    local LAT_STEPS = 12
    local SPIN_SPEED = 0.05 -- full turns per second (one turn every 20 seconds)

    -- Unit sphere points, built once and reused for every frame.
    local spherePoints = {}
    for lat = 0, LAT_STEPS do
        spherePoints[lat] = {}
        local theta = math.pi * lat / LAT_STEPS
        local st, ct = math.sin(theta), math.cos(theta)
        for lon = 0, LON_STEPS do
            local phi = 2 * math.pi * lon / LON_STEPS
            spherePoints[lat][lon] = Vector(math.cos(phi) * st, math.sin(phi) * st, ct)
        end
    end

    local function addVertex(pos, u, v)
        mesh.Position(pos)
        mesh.TexCoord(0, u, v)
        mesh.Color(255, 255, 255, 255)
        mesh.AdvanceVertex()
    end

    function ENT:Draw()
        local radius = self:GetNWFloat("PlanetRadius", 48)
        local pos = self:GetPos()
        local spin = (CurTime() * SPIN_SPEED) % 1

        -- Soft glow around the planet.
        render.SetMaterial(glowMat)
        render.DrawSprite(pos, radius * 4.5, radius * 4.5, Color(110, 170, 255, 70))
        render.DrawSprite(pos, radius * 2.6, radius * 2.6, Color(150, 200, 255, 80))

        -- Textured sphere with a rotating texture for the spin.
        render.SetMaterial(planetMat)
        mesh.Begin(MATERIAL_TRIANGLES, LON_STEPS * LAT_STEPS * 6)
        for lat = 0, LAT_STEPS - 1 do
            local row1 = spherePoints[lat]
            local row2 = spherePoints[lat + 1]
            local v1 = lat / LAT_STEPS
            local v2 = (lat + 1) / LAT_STEPS
            for lon = 0, LON_STEPS - 1 do
                local p1 = pos + row1[lon] * radius
                local p2 = pos + row1[lon + 1] * radius
                local p3 = pos + row2[lon + 1] * radius
                local p4 = pos + row2[lon] * radius
                local u1 = lon / LON_STEPS + spin
                local u2 = (lon + 1) / LON_STEPS + spin

                addVertex(p1, u1, v1)
                addVertex(p2, u2, v1)
                addVertex(p3, u2, v2)
                addVertex(p1, u1, v1)
                addVertex(p3, u2, v2)
                addVertex(p4, u1, v2)
            end
        end
        mesh.End()
    end
end
