SWEP.Base = "weapon_base"

SWEP.PrintName    = "The Raytracing Gun"
SWEP.Author       = "BR3XALITYalt"
SWEP.Contact      = ""
SWEP.Purpose      = "An AR2 that only fires the fun part, with an X-ray trail."
SWEP.Instructions = "Left click: fire an energy orb. Right click: nothing."
SWEP.Category     = "The Fun Guns - Other"

SWEP.Spawnable = true
SWEP.AdminOnly = false

SWEP.Slot    = 2
SWEP.SlotPos = 2

SWEP.Primary.ClipSize    = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic   = true
SWEP.Primary.Ammo        = "none"
SWEP.Primary.Delay       = 0.75

SWEP.Secondary.ClipSize    = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic   = false
SWEP.Secondary.Ammo        = "none"
SWEP.Secondary.Delay       = 0.75

SWEP.DrawAmmo      = false
SWEP.DrawCrosshair = true

SWEP.UseHands   = true
SWEP.ViewModel  = "models/weapons/c_irifle.mdl"
SWEP.WorldModel = "models/weapons/w_irifle.mdl"
SWEP.HoldType   = "ar2"

-- Orb and Trail settings (tweak as desired)
SWEP.OrbLifetime   = 120
SWEP.OrbSpeed      = 1500
SWEP.OrbRadius     = 18
SWEP.OrbSoundFire  = "Weapon_Combine.Special1"
SWEP.TrailFade     = 10
SWEP.TrailMinDist  = 32
SWEP.TrailWidth    = 12
SWEP.TrailColor    = Color(80, 180, 255)

function SWEP:Initialize()
    -- Read from config (runs on both client and server)
    if FUNGUNS_CONFIG then
        self.OrbLifetime = FUNGUNS_CONFIG:GetValue("theraytracinggun", "OrbLifetime")
        self.OrbSpeed = FUNGUNS_CONFIG:GetValue("theraytracinggun", "OrbSpeed")
        self.OrbRadius = FUNGUNS_CONFIG:GetValue("theraytracinggun", "OrbRadius")
        self.Primary.Delay = FUNGUNS_CONFIG:GetValue("theraytracinggun", "Delay")
        self.TrailFade = FUNGUNS_CONFIG:GetValue("theraytracinggun", "TrailFade")
        self.TrailMinDist = FUNGUNS_CONFIG:GetValue("theraytracinggun", "TrailMinDist")
        self.TrailWidth = FUNGUNS_CONFIG:GetValue("theraytracinggun", "TrailWidth")
    end
    
    self:SetHoldType(self.HoldType)
end

function SWEP:CanPrimaryAttack()
    return CurTime() >= self:GetNextPrimaryFire()
end

function SWEP:PrimaryAttack()
    if not self:CanPrimaryAttack() then return end
    self:SetNextPrimaryFire(CurTime() + self.Primary.Delay)

    local owner = self:GetOwner()
    if IsValid(owner) then
        owner:SetAnimation(PLAYER_ATTACK1)
    end

    self:SendWeaponAnim(ACT_VM_SECONDARYATTACK)
    self:EmitSound(self.OrbSoundFire)

    if SERVER then
        self:LaunchOrb()
    end
end

function SWEP:SecondaryAttack()
    self:SetNextSecondaryFire(CurTime() + self.Secondary.Delay)
end

function SWEP:LaunchOrb()
    local owner = self:GetOwner()
    if not IsValid(owner) then return end

    local aimDir = owner:GetAimVector()
    local spawnPos = owner:GetShootPos() + aimDir * 64

    local tr = util.TraceHull({
        start  = owner:GetShootPos(),
        endpos = spawnPos,
        mins   = Vector(-self.OrbRadius, -self.OrbRadius, -self.OrbRadius),
        maxs   = Vector(self.OrbRadius, self.OrbRadius, self.OrbRadius),
        filter = owner,
        mask   = MASK_SOLID
    })

    if tr.Hit then
        spawnPos = tr.HitPos - aimDir * self.OrbRadius
    end

    local orb = ents.Create("prop_combine_ball")
    if not IsValid(orb) then return end

    orb:SetPos(spawnPos)
    orb:SetAngles(aimDir:Angle())
    orb:SetOwner(owner)
    orb:Spawn()
    orb:Activate()

    orb:SetSaveValue("m_flRadius", self.OrbRadius)
    orb:SetSaveValue("m_flSpeed", self.OrbSpeed)
    orb:SetSaveValue("m_flLifeTime", CurTime() + self.OrbLifetime)
    orb:SetSaveValue("m_flLastBounceTime", 0)
    orb:SetSaveValue("m_nMaxBounces", 999999)
    orb:SetSaveValue("m_nBounceCount", 0)
    orb:SetSaveValue("m_bBounceDie", false)
    orb:SetSaveValue("m_bWeaponLaunched", true)

    orb:SetCollisionGroup(COLLISION_GROUP_PROJECTILE)
    orb:SetNWBool("FunPulseOrb", true)
    orb:SetNWFloat("FunPulseOrbRadius", self.OrbRadius)

    orb:PhysicsInitSphere(self.OrbRadius)

    local phys = orb:GetPhysicsObject()
    if IsValid(phys) then
        phys:Wake()
        phys:EnableGravity(false)
        -- Bounce is done in Lua below. The engine ball code removes the orb on the
        -- first contact, so the orb must not use physical collisions.
        phys:EnableCollisions(false)
        phys:SetDamping(0, 0)
        phys:SetMass(50)
        phys:SetVelocity(aimDir * self.OrbSpeed)
    end

    orb:SetModelScale(5, 0)

    orb:EmitSound(self.OrbSoundFire)

    orb:SetNWFloat("FunPulseOrbSpawnTime", CurTime())

    timer.Simple(self.OrbLifetime, function()
        if not IsValid(orb) then return end
        orb:Fire("Explode", "", 0)
        timer.Simple(0, function()
            if IsValid(orb) then orb:Remove() end
        end)
    end)
end

if SERVER then
    local orbHitTimes = {}

    hook.Add("Think", "FunPulseOrbBounce", function()
        local dt = FrameTime()
        if dt <= 0 then return end

        local orbs = ents.FindByClass("prop_combine_ball")

        for _, orb in ipairs(orbs) do
            if IsValid(orb) and orb:GetNWBool("FunPulseOrb", false) then
                local phys = orb:GetPhysicsObject()
                if IsValid(phys) then
                    local vel = phys:GetVelocity()
                    local speed = vel:Length()
                    if speed > 1 then
                        local radius = orb:GetNWFloat("FunPulseOrbRadius", 18)
                        local owner = orb:GetOwner()
                        local dir = vel / speed
                        local pos = orb:GetPos()

                        local filter = { orb }
                        if IsValid(owner) then filter[#filter + 1] = owner end
                        for _, other in ipairs(orbs) do
                            if other ~= orb then filter[#filter + 1] = other end
                        end

                        local tr = util.TraceHull({
                            start  = pos,
                            endpos = pos + dir * (speed * dt),
                            mins   = Vector(-radius, -radius, -radius),
                            maxs   = Vector(radius, radius, radius),
                            filter = filter,
                            mask   = MASK_SOLID
                        })

                        if tr.Hit then
                            local normal = tr.HitNormal
                            local reflect = dir - 2 * dir:Dot(normal) * normal
                            if reflect:LengthSqr() < 0.01 then
                                reflect = -dir
                            end
                            phys:SetVelocity(reflect * speed)

                            if tr.HitNonWorld and IsValid(tr.Entity) and tr.Entity ~= owner then
                                local now = CurTime()
                                if now - (orbHitTimes[orb] or 0) >= 0.1 then
                                    orbHitTimes[orb] = now
                                    local dmg = DamageInfo()
                                    dmg:SetDamage(100)
                                    dmg:SetDamageType(DMG_GENERIC)
                                    dmg:SetAttacker(IsValid(owner) and owner or orb)
                                    dmg:SetInflictor(orb)
                                    tr.Entity:TakeDamageInfo(dmg)
                                end
                            end
                        end
                    end
                end
            end
        end
    end)

    hook.Add("EntityRemoved", "FunPulseOrbCleanup", function(ent)
        orbHitTimes[ent] = nil
    end)
end

if CLIENT then

    local trailMat = Material("sprites/laserbeam")
    local trails   = {}
    local nextScan = 0

    local function updateTrails()
        local trailFade = FUNGUNS_CONFIG and FUNGUNS_CONFIG:GetValue("theraytracinggun", "TrailFade") or 10
        local trailMinDist = FUNGUNS_CONFIG and FUNGUNS_CONFIG:GetValue("theraytracinggun", "TrailMinDist") or 32
        
        for orb, data in pairs(trails) do
            if data.fading then
                if CurTime() - data.fadeStart >= trailFade then
                    trails[orb] = nil
                end
            else
                if IsValid(orb) then
                    local pos  = orb:GetPos()
                    local last = data.points[#data.points]
                    if not last or last:DistToSqr(pos) >= trailMinDist * trailMinDist then
                        data.points[#data.points + 1] = pos
                    end
                else
                    data.fading    = true
                    data.fadeStart = CurTime()
                end
            end
        end

        if CurTime() >= nextScan then
            nextScan = CurTime() + 0.1
            for _, orb in ipairs(ents.FindByClass("prop_combine_ball")) do
                if IsValid(orb) and not trails[orb] and orb:GetNWBool("FunPulseOrb", false) then
                    trails[orb] = { points = { orb:GetPos() }, fading = false }
                end
            end
        end
    end
    hook.Add("Think", "FunPulseTrailThink", updateTrails)

    hook.Add("PostDrawTranslucentRenderables", "FunPulseTrailDraw", function(bDrawingDepth, bDrawingSkybox)
        if bDrawingDepth or bDrawingSkybox then return end
        if next(trails) == nil then return end

        cam.IgnoreZ(true)
        render.SetMaterial(trailMat)

        local trailFade = FUNGUNS_CONFIG and FUNGUNS_CONFIG:GetValue("theraytracinggun", "TrailFade") or 10
        local trailWidth = FUNGUNS_CONFIG and FUNGUNS_CONFIG:GetValue("theraytracinggun", "TrailWidth") or 12
        local trailColor = Color(80, 180, 255) -- Note: Color isn't easily configurable via simple convars without more complex logic, keeping default for now.

        for _, data in pairs(trails) do
            local alpha = 255
            if data.fading then
                local t = math.Clamp((CurTime() - data.fadeStart) / trailFade, 0, 1)
                alpha = math.floor(255 * (1 - t))
            end

            if alpha > 0 then
                local col = Color(trailColor.r, trailColor.g, trailColor.b, alpha)
                for i = 1, #data.points - 1 do
                    render.DrawBeam(data.points[i], data.points[i+1], trailWidth, 0, 1, col)
                end
            end
        end

        cam.IgnoreZ(false)
    end)

    hook.Add("OnEntityRemoved", "FunPulseTrailRemoved", function(ent)
        if trails[ent] and not trails[ent].fading then
            trails[ent].fading    = true
            trails[ent].fadeStart = CurTime()
        end
    end)

end
