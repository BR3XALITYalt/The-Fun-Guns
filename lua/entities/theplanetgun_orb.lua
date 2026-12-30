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
local FIG8_CHANCE = 0.45
local FIG8_MIN_DIST = 250
local FIG8_MAX_DIST_FACTOR = 0.65
-- Periodic figure-8 solution for two equal fixed masses at (-1, 0) and (1, 0).
local FIG8_X = -0.401
local FIG8_Y = 1.527
local FIG8_VX = 1.031
local FIG8_VY = 0.192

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

    local function OrthoPerp(u)
        local ref = math.abs(u.z) < 0.9 and Vector(0, 0, 1) or Vector(1, 0, 0)
        return u:Cross(ref):GetNormalized()
    end

    function ENT:TryFigure8(ent, phys, data, planets)
        if #planets < 2 then return false end
        for i = 1, #planets - 1 do
            for j = i + 1, #planets do
                local orbA, orbB = planets[i].Orb, planets[j].Orb
                local posA, posB = orbA:GetPos(), orbB:GetPos()
                local axis = posB - posA
                local d = axis:Length()
                local pullLimit = math.min(orbA.PullRadius, orbB.PullRadius) * FIG8_MAX_DIST_FACTOR
                if d >= FIG8_MIN_DIST and d <= pullLimit then
                    local u = axis / d
                    local b1 = OrthoPerp(u)
                    local b2 = u:Cross(b1):GetNormalized()
                    local a = math.Rand(0, math.pi * 2)
                    local w = (b1 * math.cos(a) + b2 * math.sin(a)):GetNormalized()

                    -- Scale the figure-8 solution to the distance between the planets.
                    local rScale = d * 0.5
                    local vScale = math.sqrt(GRAVITY_GM / rScale)
                    local flipY = math.Rand(0, 1) < 0.5 and -1 or 1
                    local reverse = math.Rand(0, 1) < 0.5 and -1 or 1
                    local x = FIG8_X * rScale
                    local y = FIG8_Y * rScale * flipY
                    local vx = FIG8_VX * vScale * reverse
                    local vy = FIG8_VY * vScale * reverse * flipY

                    local mid = (posA + posB) * 0.5
                    local target = mid + u * x + w * y
                    local vel = u * vx + w * vy

                    -- Skip if the start point is in a wall or too close to a planet.
                    local blocked = false
                    for _, orb in ipairs({ orbA, orbB }) do
                        if target:Distance(orb:GetPos()) < (orb.Radius or 48) + 40 then
                            blocked = true
                        end
                    end
                    if not blocked then
                        local tr = util.TraceLine({
                            start = mid,
                            endpos = target,
                            filter = ent,
                            mask = MASK_SOLID_BRUSHONLY,
                        })
                        blocked = tr.Hit
                    end
                    if not blocked then
                        ent:SetPos(target)
                        phys:SetVelocity(vel)
                        phys:AddAngleVelocity(Vector(math.Rand(-30, 30), math.Rand(-30, 30), math.Rand(-30, 30)))
                        return true
                    end
                end
            end
        end
        return false
    end

    function ENT:AddOrbitProp(ent)
        local phys = ent:GetPhysicsObject()
        if not IsValid(phys) then return end

        local planets = self:GetInfluencePlanets(ent:GetPos())
        if #planets == 0 then return end

        local data = {
            Phys = phys,
            AllPhys = GetPhysicsObjects(ent),
        }

        for _, p in ipairs(data.AllPhys) do
            p:Wake()
            p:EnableGravity(false)
        end

        local madeFigure8 = false
        if math.Rand(0, 1) < FIG8_CHANCE then
            madeFigure8 = self:TryFigure8(ent, phys, data, planets)
        end

        if not madeFigure8 then
            -- Start with an orbit velocity for the current distance. Gravity then
            -- bends it into an ellipse with its own radius.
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
            local speed = math.sqrt(GRAVITY_GM / orbitDist) * math.Rand(0.82, 1.08)
            local vel = tangent * speed + radial * (speed * math.Rand(-0.08, 0.08))

            phys:SetVelocity(vel)
            phys:AddAngleVelocity(Vector(math.Rand(-40, 40), math.Rand(-40, 40), math.Rand(-40, 40)))
        end

        self.OrbProps[ent] = data
    end

    function ENT:ReleaseSingle(ent)
        self.OrbProps[ent] = nil
        if IsValid(ent) then
            for _, p in ipairs(GetPhysicsObjects(ent)) do
                p:EnableGravity(true)
                p:Wake()
            end
        end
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
                local pos = ent:GetPos()
                local vel = ent:GetVelocity()

                -- Integrate gravity from every planet in range.
                for _ = 1, SIM_SUBSTEPS do
                    local accel = Vector(0, 0, 0)
                    for _, orb in ipairs(planets) do
                        local diff = orb:GetPos() - pos
                        local dist = diff:Length()
                        if dist <= orb.PullRadius and dist > 0.001 then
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

                local stillPulled = false
                for _, orb in ipairs(planets) do
                    if pos:DistToSqr(orb:GetPos()) <= (orb.PullRadius * 1.6) ^ 2 then
                        stillPulled = true
                        break
                    end
                end

                if stillPulled and not ent:IsPlayerHolding() then
                    for _, p in ipairs(data.AllPhys) do
                        if IsValid(p) then
                            p:Wake()
                            p:EnableGravity(false)
                        end
                    end
                    phys:SetVelocity(vel)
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
        for ent, _ in pairs(self.OrbProps) do
            if IsValid(ent) then
                local phys = ent:GetPhysicsObject()
                if IsValid(phys) then
                    for i = 0, ent:GetPhysicsObjectCount() - 1 do
                        local p = ent:GetPhysicsObjectNum(i)
                        if IsValid(p) then
                            p:EnableGravity(true)
                            p:Wake()
                        end
                    end
                    if blast then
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
