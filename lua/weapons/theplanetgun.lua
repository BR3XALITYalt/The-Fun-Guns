SWEP.PrintName = "The Planet Gun"
    
SWEP.Author = "BR3XALITY"
SWEP.Purpose = "Fire a tiny planet that freezes, orbits props, then explodes."
SWEP.Instructions = "left click to launch a planet, right click to remove the planet you face"
SWEP.Category = "The Fun Guns - Guns"
SWEP.Spawnable= true
SWEP.AdminOnly = false

SWEP.Base = "weapon_base"

local ShootSound = Sound("shoot/short.mp3")
SWEP.Primary.Damage = 0 --The amount of damage will the weapon do
SWEP.Primary.TakeAmmo = 1 -- How much ammo will be taken per shot
SWEP.Primary.ClipSize = 2147483647  -- How much bullets are in the mag
SWEP.Primary.Ammo = "Pistol" --The ammo type will it use
SWEP.Primary.DefaultClip = 2147483647 -- How much bullets preloaded when spawned
SWEP.Primary.Spread = 0 -- The spread when shot
SWEP.Primary.NumberofShots = 1 -- Number of bullets when shot
SWEP.Primary.Automatic = false -- Is it automatic
SWEP.Primary.Recoil = 0 -- The amount of recoil
SWEP.Primary.Delay = 1.2 -- Delay before the next shot
SWEP.Primary.Force = 10
SWEP.Secondary.ClipSize		= -1
SWEP.Secondary.DefaultClip	= -1
SWEP.Secondary.Automatic	= false
SWEP.Secondary.Ammo		= "none"

SWEP.Slot = 2
SWEP.SlotPos = 1
SWEP.DrawCrosshair = true --Does it draw the crosshair
SWEP.DrawAmmo = true
SWEP.Weight = 5 --Priority when the weapon your currently holding drops
SWEP.AutoSwitchTo = false
SWEP.AutoSwitchFrom = false
SWEP.ViewModelFlip		= false
SWEP.ViewModelFOV		= 60
SWEP.ViewModel			= "models/weapons/c_pistol.mdl"
SWEP.WorldModel			= "models/weapons/w_pistol.mdl"
SWEP.UseHands           = true

SWEP.HoldType = "Pistol" 

SWEP.FiresUnderwater = false

SWEP.ReloadSound = "sound/epicreload.wav"

SWEP.CSMuzzleFlashes = true

-- Planet settings
SWEP.OrbRadius = 48
SWEP.LaunchSpeed = 1400
SWEP.EaseTime = 1.6
SWEP.PullRadius = 700
SWEP.OrbitAngularSpeed = 1.1
SWEP.FreezeTime = 20
SWEP.ShrinkTime = 2.0
SWEP.BlastRadius = 900
SWEP.BlastSpeed = 1500

function SWEP:Initialize()
util.PrecacheSound(ShootSound) 
util.PrecacheSound(self.ReloadSound) 
self:SetWeaponHoldType( self.HoldType )
end 

function SWEP:PrimaryAttack()
if ( not self:CanPrimaryAttack() ) then return end
local rnda = self.Primary.Recoil * -1 
local rndb = self.Primary.Recoil * math.random(-1, 1) 
 
self:ShootEffects()
self:EmitSound(ShootSound)
self.Owner:ViewPunch( Angle( rnda,rndb,rnda ) ) 
self:TakePrimaryAmmo(self.Primary.TakeAmmo) 
 
self:SetNextPrimaryFire( CurTime() + self.Primary.Delay ) 

if SERVER then
self:LaunchPlanet()
end
end 

function SWEP:LaunchPlanet()
local owner = self:GetOwner()
if not IsValid(owner) then return end

local aimDir = owner:GetAimVector():GetNormalized()
local radius = self.OrbRadius
local startPos = owner:GetShootPos() + aimDir * 80

local shootPos = owner:GetShootPos()
local tr = util.TraceLine({
start = shootPos,
endpos = startPos,
filter = owner,
mask = MASK_SOLID_BRUSHONLY,
})

if tr.Hit then
local dist = math.max(shootPos:Distance(tr.HitPos) - radius, 20)
startPos = shootPos + aimDir * dist
end

local orb = ents.Create("theplanetgun_orb")
if not IsValid(orb) then return end

orb:SetPos(startPos)
orb:SetOwner(owner)
orb:Spawn()
orb:Activate()

orb:StartPlanet({
Dir = aimDir,
Speed = self.LaunchSpeed,
EaseTime = self.EaseTime,
Radius = radius,
PullRadius = self.PullRadius,
OrbitAngularSpeed = self.OrbitAngularSpeed,
FreezeDuration = self.FreezeTime,
ShrinkDuration = self.ShrinkTime,
BlastRadius = self.BlastRadius,
BlastSpeed = self.BlastSpeed,
})
end

function SWEP:SecondaryAttack()
if CurTime() < (self:GetNextSecondaryFire() or 0) then return end
self:SetNextSecondaryFire( CurTime() + 0.25 )
if SERVER then
self:RemoveFacedPlanet()
end
end

function SWEP:RemoveFacedPlanet()
local owner = self:GetOwner()
if not IsValid(owner) then return end

local shootPos = owner:GetShootPos()
local aimDir = owner:GetAimVector():GetNormalized()
local best, bestDist

for _, orb in ipairs(ents.FindByClass("theplanetgun_orb")) do
if IsValid(orb) then
local toOrb = orb:GetPos() - shootPos
local along = toOrb:Dot(aimDir)
if along > 0 then
local radius = orb:GetNWFloat("PlanetRadius", self.OrbRadius)
local closest = shootPos + aimDir * along
local off = orb:GetPos():Distance(closest)
local tolerance = radius + math.max(60, along * 0.05)
if off <= tolerance and (not bestDist or along < bestDist) then
best, bestDist = orb, along
end
end
end
end

if IsValid(best) then
best:EmitSound("Weapon_Combine.Special1")
best:Remove()
end
end

function SWEP:Reload()
self:EmitSound(Sound(self.ReloadSound)) 
        self:DefaultReload( ACT_VM_RELOAD );
end
