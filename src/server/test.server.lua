local Silo = require(script.Parent.Packages.silo)
local Sequent = require(script.Parent.Packages.sequent)
local Attacker = require(script.Parent.Attacker)

local Zombie = Attacker.new({
	entityState = Silo.new({}),
	name = "Zombie",

	canBeTargetted = function(p: Player)
		return p.Name == "bogna48"
	end,
})

function Zombie:Attack(target: Player)
	warn("OWCH")
end

Zombie:Listen("StartAttacking", function(event)
	if Zombie:CanAttack() then
		Zombie:Attack(event.Value)
		event:Cancel()
	end
end, Sequent.Priority.Highest)

Zombie:Listen("StartAttacking", function(event)
	Zombie:StartAttacking()
end, Sequent.Priority.Normal)
