-- The Fists Of Brock
-- Part of "The Fun Guns" collection

if SERVER then
    AddCSLuaFile()
end

SWEP.PrintName       = "The Fists Of Brock"
SWEP.Author          = "BR3XALITYalt"
SWEP.Purpose         = "Become one punch man! but not actually one punch man, that's copyright."
SWEP.Instructions    = "Left click to punch. Hold to accelerate and lock on."
SWEP.Category        = "The Fun Guns - Other"
SWEP.Spawnable       = true
SWEP.AdminOnly       = false
SWEP.Base            = "weapon_base"

SWEP.ViewModel       = "models/weapons/c_arms.mdl"
SWEP.WorldModel      = ""
SWEP.ViewModelFOV    = 54
-- c_arms.mdl already contains the arms. UseHands = true asks GMod for the
-- player's hands model instead, which is missing for many player models and
-- makes the fists invisible.
SWEP.UseHands        = false

SWEP.Slot            = 0
SWEP.SlotPos         = 1
SWEP.DrawAmmo        = false
SWEP.DrawCrosshair   = false

SWEP.Primary.ClipSize    = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic   = true
SWEP.Primary.Ammo        = "none"
SWEP.Primary.Delay       = 0.40

SWEP.Secondary.ClipSize    = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic   = false
SWEP.Secondary.Ammo        = "none"

SWEP.SwingSound = "WeaponFrag.Throw"
SWEP.HitSound   = "Flesh.ImpactHard"
SWEP.LayerSound = "physics/body/body_medium_impact_hard3"

SWEP.PunchRange     = 75
SWEP.PunchDamage    = 500
SWEP.BlastForce     = 20000
SWEP.LaunchVelocity = 1800
SWEP.RagdollDamage  = 50
SWEP.DamageScalePerHit = 1.5

SWEP.MinDelay      = 0.08
SWEP.RampDuration  = 1.50

SWEP.AnimSpeedMax = 3.0
SWEP.RecoilBase   = 2.0
SWEP.RecoilMin    = 0.5

SWEP.LockDelay        = 0.90
SWEP.LockRange        = 400
SWEP.LockChaseRangeMul= 1.5
SWEP.LockStandoff     = 45
SWEP.LockEaseRate     = 12
SWEP.PunchAimHeight   = -15
SWEP.LockDeathGrace   = 0.5

function SWEP:Initialize()
    self:SetHoldType("fist")
    util.PrecacheSound(self.HitSound)
    util.PrecacheSound(self.LayerSound)
    util.PrecacheSound(self.SwingSound)
    self.HoldTime = 0
    self.LockTarget = nil
    self.DeathGrace = nil
    self.HitCount = 0

    if FUNGUNS_CONFIG then
        self.PunchRange = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "PunchRange")
        self.PunchDamage = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "PunchDamage")
        self.RagdollDamage = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "RagdollDamage")
        self.BlastForce = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "BlastForce")
        self.LaunchVelocity = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "LaunchVelocity")
        self.MinDelay = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "MinDelay")
        self.RampDuration = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "RampDuration")
        self.AnimSpeedMax = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "AnimSpeedMax")
        self.RecoilBase = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "RecoilBase")
        self.RecoilMin = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "RecoilMin")
        self.LockDelay = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "LockDelay")
        self.LockRange = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "LockRange")
        self.LockChaseRangeMul = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "LockChaseRangeMul")
        self.LockStandoff = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "LockStandoff")
        self.LockEaseRate = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "LockEaseRate")
        self.PunchAimHeight = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "PunchAimHeight")
        self.LockDeathGrace = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "LockDeathGrace")
        self.DamageScalePerHit = FUNGUNS_CONFIG:GetValue("thefistsofbrock", "DamageScalePerHit")
    end

    if CLIENT then
        hook.Add("CalcView", "FistsOfBrock_LockView", function(ply, pos, angles, fov)
            if not IsValid(ply) or ply ~= LocalPlayer() then return end
            local wep = ply:GetActiveWeapon()
            if not IsValid(wep) or wep:GetClass() ~= "thefistsofbrock" then return end

            local tgt = wep:GetNWEntity("LockTarget")
            if not IsValid(tgt) then return end

            -- Force aim position to always be below player's eye level
            local aimPos = tgt:GetPos() + Vector(0, 0, -10)
            aimPos.z = math.min(aimPos.z, pos.z - 30)
            
            local want = (aimPos - pos):Angle()
            local lerped = LerpAngle(1 - math.exp(-14 * FrameTime()), angles, want)

            return {
                origin = pos,
                angles = lerped,
                fov    = fov,
                drawviewmodel = true,
            }
        end)
    end
end

function SWEP:OnRemove()
    if SERVER then self:ClearLock() end
end

function SWEP:Deploy()
    self.HoldTime = 0
    self.DeathGrace = nil
    self.HitCount = 0
    self:ClearLock()
    local owner = self:GetOwner()
    if IsValid(owner) and owner:IsPlayer() then
        local vm = owner:GetViewModel()
        if IsValid(vm) then
            local seq = vm:LookupSequence("fists_draw")
            if seq and seq >= 0 then
                vm:SendViewModelMatchingSequence(seq)
            end
        end
    end
    return true
end

function SWEP:Holster()
    self.HoldTime = 0
    self.DeathGrace = nil
    self.HitCount = 0
    self:ClearLock()
    return true
end

function SWEP:OnDrop()
    self:Remove()
end

function SWEP:ClearLock()
    if SERVER then
        self.LockTarget = nil
        self:SetNWEntity("LockTarget", NULL)
    end
end

function SWEP:IsLockable(ent, owner)
    if not IsValid(ent) then return false end
    if ent == owner then return false end
    if ent:GetClass() == "worldspawn" then return false end

    if ent:IsNPC() or ent:IsNextBot() or ent:IsPlayer() then
        return (ent:Health() or 0) > 0
    end

    if ent:IsRagdoll() then
        if ent.GetRagdollOwner and ent:GetRagdollOwner() == owner then return false end
        if ent.ZippyGoreMod3_IsGibRagdoll then return false end
        if ZippyGoreMod3_Gibs then
            for _, gib in ipairs(ZippyGoreMod3_Gibs) do
                if gib == ent then return false end
            end
        end
        return true
    end

    if ent:GetClass():find("^prop_") or ent:GetMoveType() == MOVETYPE_VPHYSICS then
        return true
    end

    return false
end

function SWEP:FindRagdollFor(ent)
    if not IsValid(ent) then return nil end

    if ent.GetRagdollEntity then
        local rag = ent:GetRagdollEntity()
        if IsValid(rag) then return rag end
    end

    local npcPos = ent:GetPos()
    local best, bestD
    for _, rag in ipairs(ents.FindByClass("prop_ragdoll")) do
        if IsValid(rag) and not rag.ZippyGoreMod3_IsGibRagdoll then
            if rag.GetRagdollOwner and rag:GetRagdollOwner() == ent then
                return rag
            end

            local d = rag:GetPos():DistToSqr(npcPos)
            if d < 200 * 200 and (not bestD or d < bestD) then
                best, bestD = rag, d
            end
        end
    end

    return best
end

function SWEP:UpdateLock(owner)
    local holding = owner:KeyDown(IN_ATTACK) and (self.HoldTime or 0) >= self.LockDelay
    if not holding then
        self.DeathGrace = nil
        self.HitCount = 0
        self:ClearLock()
        return
    end

    local tgt = self.LockTarget

    if IsValid(tgt) then
        local isRagdoll = tgt:IsRagdoll()
        local isDeadLiving = false
        if not isRagdoll then
            isDeadLiving = (tgt:Health() or 0) <= 0
        end

        if isDeadLiving then
            local rag = self:FindRagdollFor(tgt)
            if IsValid(rag) then
                tgt = rag
                self.DeathGrace = nil
            else
                self.DeathGrace = self.DeathGrace or CurTime()
                if CurTime() - self.DeathGrace > self.LockDeathGrace then
                    tgt = nil
                    self.DeathGrace = nil
                end
            end
        end

        if IsValid(tgt) then
            local farAway = tgt:GetPos():DistToSqr(owner:GetPos()) >
                (self.LockRange * self.LockChaseRangeMul) ^ 2
            if farAway then
                tgt = nil
            end
        end
    else
        tgt = nil
        self.DeathGrace = nil
    end

    if not IsValid(tgt) then
        self:ClearLock()
        return
    end

    self.LockTarget = tgt
    self:SetNWEntity("LockTarget", tgt)

    local ownerPos = owner:GetPos()
    local tgtPos = tgt:GetPos()
    
    local toTarget = Vector(tgtPos.x - ownerPos.x, tgtPos.y - ownerPos.y, 0)
    local distance = toTarget:Length()
    
    if distance < 0.1 then return end
    
    local dir = toTarget / distance
    
    local desired = Vector(
        tgtPos.x - dir.x * self.LockStandoff,
        tgtPos.y - dir.y * self.LockStandoff,
        ownerPos.z
    )
    
    local current = ownerPos
    local alpha = 1 - math.exp(-self.LockEaseRate * FrameTime())
    local nextPos = Vector(
        current.x + (desired.x - current.x) * alpha,
        current.y + (desired.y - current.y) * alpha,
        current.z
    )
    
    local tr = util.TraceHull({
        start = current,
        endpos = nextPos,
        mins = owner:OBBMins(),
        maxs = owner:OBBMaxs(),
        filter = {owner, tgt},
        mask = MASK_SOLID,
    })
    
    if tr.Hit then
        nextPos.x = current.x
        nextPos.y = current.y
    end
    
    owner:SetPos(nextPos)
    owner:SetVelocity(Vector(0, 0, 0))
    
    local faceAng = (tgtPos - ownerPos):Angle()
    owner:SetAngles(Angle(0, faceAng.y, 0))
end

function SWEP:Think()
    local owner = self:GetOwner()
    if not IsValid(owner) then
        self.HoldTime = 0
        self.HitCount = 0
        if SERVER then self:ClearLock() end
        return
    end

    if owner:KeyDown(IN_ATTACK) then
        self.HoldTime = (self.HoldTime or 0) + FrameTime()
    else
        self.HoldTime = 0
        self.HitCount = 0
    end

    if SERVER then
        self:UpdateLock(owner)
    end
end

function SWEP:GetRampedDelay()
    local base = self.Primary.Delay
    local minD = self.MinDelay
    local dur  = self.RampDuration
    local held = self.HoldTime or 0

    if dur <= 0 then return minD end

    local x = math.Clamp(held / dur, 0, 1)
    local eased = x * x * (3 - 2 * x)
    return base + (minD - base) * eased
end

function SWEP:CanPrimaryAttack()
    return CurTime() >= (self:GetNextPrimaryFire() or 0)
end

function SWEP:PrimaryAttack()
    if not self:CanPrimaryAttack() then return end

    local delay = self:GetRampedDelay()
    self:SetNextPrimaryFire(CurTime() + delay)

    local owner = self:GetOwner()
    if not IsValid(owner) then return end

    local anim = "fists_left"
    if math.random() > 0.5 then
        anim = "fists_right"
    end

    if owner:IsPlayer() then
        local vm = owner:GetViewModel()
        if IsValid(vm) then
            local seq = vm:LookupSequence(anim)
            if seq and seq >= 0 then
                vm:SendViewModelMatchingSequence(seq)
                local animRate = math.Clamp(self.Primary.Delay / delay, 1, self.AnimSpeedMax)
                vm:SetPlaybackRate(animRate)
            end
        end
    end

    self:EmitSound(self.SwingSound, 75, math.random(95, 110))

    if SERVER then
        self:DoPunch()
    end
end

function SWEP:SecondaryAttack()
end

function SWEP:Reload()
end

function SWEP:DoPunch()
    local owner = self:GetOwner()
    if not IsValid(owner) then return end

    local pos = owner:GetShootPos()

    local dir
    if SERVER and IsValid(self.LockTarget) then
        local aimPos = self.LockTarget:GetPos() + Vector(0, 0, self.PunchAimHeight)
        dir = (aimPos - pos):GetNormalized()
        if dir:LengthSqr() < 0.01 then
            dir = owner:GetAimVector()
        end
    else
        dir = owner:GetAimVector():GetNormalized()
    end

    local tr = util.TraceHull({
        start  = pos,
        endpos = pos + dir * self.PunchRange,
        filter = owner,
        mins   = Vector(-10, -10, -10),
        maxs   = Vector(10, 10, 10),
        mask   = MASK_SHOT,
    })

    if not tr.Hit then return end

    local hit = tr.Entity
    if not IsValid(hit) then return end

    if SERVER and tr.Hit and IsValid(hit) and hit ~= owner then
        if self:IsLockable(hit, owner) then
            if self.LockTarget ~= hit then
                self.HitCount = 0
            end
            self.LockTarget = hit
            self:SetNWEntity("LockTarget", hit)
        end
    end

    local damageMult = math.pow(self.DamageScalePerHit, self.HitCount)
    local scaledLivingDamage = self.PunchDamage * damageMult
    local scaledRagdollDamage = self.RagdollDamage * damageMult

    self.HitCount = self.HitCount + 1

    sound.Play(self.HitSound, tr.HitPos, 90, 70, 1.0)
    sound.Play(self.HitSound, tr.HitPos, 90, 62, 0.70)
    sound.Play(self.LayerSound, tr.HitPos, 90, 45, 0.60)

    local ed = EffectData()
    ed:SetOrigin(tr.HitPos)
    ed:SetNormal(tr.HitNormal)
    ed:SetScale(2)
    util.Effect("ManhackSparks", ed)

    if hit:IsRagdoll() then
        local dmg = DamageInfo()
        dmg:SetDamage(scaledRagdollDamage)
        dmg:SetDamageType(DMG_CLUB)
        dmg:SetAttacker(owner)
        dmg:SetInflictor(self)
        dmg:SetDamagePosition(tr.HitPos)
        dmg:SetDamageForce(dir * self.BlastForce)
        hit:TakeDamageInfo(dmg)

        if IsValid(hit) then
            local phys = hit:GetPhysicsObject()
            if IsValid(phys) then
                phys:Wake()
                phys:ApplyForceCenter(dir * self.BlastForce)
                phys:AddVelocity(dir * self.LaunchVelocity)
            end
        end

        if owner:IsPlayer() then
            local speedRatio = self.MinDelay / self:GetRampedDelay()
            local speedT     = math.Clamp(speedRatio, 0, 1)
            local kickMag    = self.RecoilBase + (self.RecoilMin - self.RecoilBase) * speedT
            owner:SetViewPunchAngles(Angle(-kickMag, 0, 0))
        end
        return
    end

    if hit:GetMoveType() == MOVETYPE_VPHYSICS and IsValid(hit:GetPhysicsObject()) then
        local phys = hit:GetPhysicsObject()
        if phys:IsValid() then
            phys:Wake()
            phys:ApplyForceCenter(dir * self.BlastForce)
            phys:AddVelocity(dir * self.LaunchVelocity)
        end
    end

    if hit:IsNPC() or hit:IsPlayer() or hit:IsNextBot() then
        local dmg = DamageInfo()
        dmg:SetDamage(scaledLivingDamage)
        dmg:SetDamageType(DMG_CLUB)
        dmg:SetAttacker(owner)
        dmg:SetInflictor(self)
        dmg:SetDamagePosition(tr.HitPos)
        dmg:SetDamageForce(dir * self.BlastForce)
        hit:TakeDamageInfo(dmg)

        local launch = dir * self.LaunchVelocity
        hit:SetVelocity(launch)

        if hit.GetRagdollEntity then
            local rag = hit:GetRagdollEntity()
            if IsValid(rag) then
                rag:SetVelocity(launch)
            end
        end
    end

    if owner:IsPlayer() then
        local speedRatio = self.MinDelay / self:GetRampedDelay()
        local speedT     = math.Clamp(speedRatio, 0, 1)
        local kickMag    = self.RecoilBase + (self.RecoilMin - self.RecoilBase) * speedT
        owner:SetViewPunchAngles(Angle(-kickMag, 0, 0))
    end
end
