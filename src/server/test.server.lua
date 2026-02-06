--!nocheck
local Silo = require(script.Parent.Packages.silo)
local Sequent = require(script.Parent.Packages.sequent)
local Attacker = require(script.Parent.Attacker)

local function createTestAttacker(speed: number, baseColor: BrickColor)
	-- Set up example part:
	local DebrisFolder = Instance.new("Folder", workspace)
	DebrisFolder.Name = "Debris"

	local Humanoid = Instance.new("Model")
	local PrimaryPart = Instance.new("Part")
	PrimaryPart.Size = Vector3.one * 2
	PrimaryPart.Shape = Enum.PartType.Ball
	PrimaryPart.Anchored = true
	PrimaryPart.CanCollide = false
	PrimaryPart.BrickColor = baseColor
	PrimaryPart.Material = Enum.Material.ForceField
	PrimaryPart.Transparency = 0.2

	Humanoid.PrimaryPart = PrimaryPart
	PrimaryPart.Parent = Humanoid
	Humanoid.Parent = DebrisFolder

	-- Set up the attacker:
	local Orb = Attacker.new({
		entityState = Silo.new({}),
		name = "Orb",
		humanoid = Humanoid,
		speed = speed,
		maxTargetDistance = 15,

		canBeTargetted = function(p: Player)
			return p.Name == "bogna48"
		end,
	})

	function Orb:Attack(target: Player)
		if target.Character and target.Character:FindFirstChild("Humanoid") then
			target.Character.Humanoid:TakeDamage(5)
		end
	end

	Orb:Listen("StartAttacking", function(event)
		if Orb:CanAttack() then
			Orb.humanoid.PrimaryPart.BrickColor = BrickColor.Red()
			Orb:Attack(event.Value)
			event:Cancel()
		end
	end, Sequent.Priority.Highest)

	Orb:Listen("StartAttacking", function(event)
		Orb.humanoid.PrimaryPart.BrickColor = BrickColor.new("Neon orange")
		Orb:StartAttacking()
	end, Sequent.Priority.Normal)

	Orb:Listen("StopAttacking", function(...)
		Orb.humanoid.PrimaryPart.BrickColor = baseColor
	end)
end

createTestAttacker(0.5, BrickColor.Random())
createTestAttacker(0.1, BrickColor.Random())
createTestAttacker(0.05, BrickColor.Random())