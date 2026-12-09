-- Path of Building Community Fork
--
-- Module: Estimate 1.0
-- LOCAL ESTIMATE, NOT GAME DATA. Hand-applies numbers from the Path of Exile 2 1.0.0 patch notes to the
-- 0.5 skill data so a few skills can be compared before the real 1.0 export exists. Every entry cites the
-- line of the saved notes it comes from (~/poe2/patch-notes/1.0.0/notes.txt). Delete this file and its
-- hook in Modules/Data.lua once upstream ships 1.0 data.
--
-- The notes give a value at two or three gem levels only. For the levels in between, the ratio new/old is
-- interpolated linearly by gem level; outside the stated range it is held at the nearest stated ratio.
-- Disable with the environment variable POB_ESTIMATE=0.
--
local applied = { }

local function ratioAt(anchorRatios, level)
	local lo, hi
	for anchorLevel in pairs(anchorRatios) do
		if anchorLevel <= level and (not lo or anchorLevel > lo) then lo = anchorLevel end
		if anchorLevel >= level and (not hi or anchorLevel < hi) then hi = anchorLevel end
	end
	if not lo then return anchorRatios[hi] end
	if not hi or lo == hi then return anchorRatios[lo] end
	local t = (level - lo) / (hi - lo)
	return anchorRatios[lo] + (anchorRatios[hi] - anchorRatios[lo]) * t
end

local function round(value, places)
	local mult = 10 ^ (places or 0)
	return math.floor(value * mult + 0.5) / mult
end

return function(data, mod, flag, skill)
	local skills = data.skills

	local function getSkill(id)
		return assert(skills[id], "Estimate1_0: no skill " .. id)
	end

	local function statColumn(statSet, statName, occurrence)
		local seen = 0
		for index, name in ipairs(statSet.stats) do
			if name == statName then
				seen = seen + 1
				if seen == (occurrence or 1) then return index end
			end
		end
		error("Estimate1_0: stat " .. statName .. " not found")
	end

	-- anchors: { [gemLevel] = { old = number the notes call "previously", new = number the notes give } }
	-- The "old" value is checked against the 0.5 data, so a wrong anchor fails loudly instead of skewing.
	local function scaleStat(note, id, setIndex, statName, anchors, opts)
		opts = opts or { }
		local statSet = getSkill(id).statSets[setIndex]
		local column = statColumn(statSet, statName, opts.occurrence)
		local scale = opts.unitScale or 1 -- e.g. 60 when the notes quote per second and the data is per minute
		local ratios = { }
		for level, anchor in pairs(anchors) do
			local have = statSet.levels[level][column] / scale
			assert(math.abs(have - anchor.old) <= (opts.tolerance or 0.06) * math.max(1, math.abs(anchor.old)),
				("Estimate1_0: %s %s level %d is %s in the data, notes say previously %s"):format(id, statName, level, have, anchor.old))
			ratios[level] = anchor.new / anchor.old
		end
		for level, row in pairs(statSet.levels) do
			row[column] = round(row[column] * ratioAt(ratios, level), opts.places or 0)
		end
		table.insert(applied, note)
	end

	local function scaleLevelField(note, id, field, anchors)
		local levels = getSkill(id).levels
		local ratios = { }
		for level, anchor in pairs(anchors) do
			assert(math.abs(levels[level][field] - anchor.old) < 0.011,
				("Estimate1_0: %s %s level %d is %s in the data, notes say previously %s"):format(id, field, level, levels[level][field], anchor.old))
			ratios[level] = anchor.new / anchor.old
		end
		for level, row in pairs(levels) do
			row[field] = round(row[field] * ratioAt(ratios, level), 2)
		end
		table.insert(applied, note)
	end

	local function setLevelField(note, id, field, old, new)
		for _, row in pairs(getSkill(id).levels) do
			assert(row[field] == old, ("Estimate1_0: %s %s is %s, expected %s"):format(id, field, tostring(row[field]), tostring(old)))
			row[field] = new
		end
		table.insert(applied, note)
	end

	local function setConstant(note, id, setIndex, statName, old, new)
		for _, pair in ipairs(getSkill(id).statSets[setIndex].constantStats) do
			if pair[1] == statName then
				assert(pair[2] == old, ("Estimate1_0: %s %s is %s, expected %s"):format(id, statName, tostring(pair[2]), tostring(old)))
				pair[2] = new
				table.insert(applied, note)
				return
			end
		end
		error("Estimate1_0: constant " .. statName .. " not found on " .. id)
	end

	local function addConstant(note, id, setIndex, statName, value)
		local constants = getSkill(id).statSets[setIndex].constantStats
		for _, pair in ipairs(constants) do
			assert(pair[1] ~= statName, ("Estimate1_0: %s already has %s"):format(id, statName))
		end
		table.insert(constants, { statName, value })
		table.insert(applied, note)
	end

	local function addBaseMod(note, id, setIndex, newMod)
		local statSet = getSkill(id).statSets[setIndex]
		statSet.baseMods = statSet.baseMods or { }
		table.insert(statSet.baseMods, newMod)
		table.insert(applied, note)
	end

	-- notes 952: Essence Drain 16.5-454.8 chaos damage per second at levels 3-20 (was 19.3-443.5); level 30 is 2368.1 (was 1955.8)
	scaleStat("Essence Drain damage over time (notes 952)", "EssenceDrainPlayer", 2, "base_chaos_damage_to_deal_per_minute", {
		[3] = { old = 19.3, new = 16.5 }, [20] = { old = 443.5, new = 454.8 }, [30] = { old = 1955.8, new = 2368.1 },
	}, { unitScale = 60 })

	-- notes 920: Incinerate 39-201.4 fire damage per second at levels 9-20 (was 11.2-57.6). Above level 20 the same
	-- ratio (about 3.5x) is assumed; the notes do not say.
	scaleStat("Incinerate damage per second (notes 920)", "IncineratePlayer", 1, "base_fire_damage_to_deal_per_minute", {
		[9] = { old = 11.2, new = 39 }, [20] = { old = 57.6, new = 201.4 },
	}, { unitScale = 60 })
	-- UPPER BOUND ONLY (POB_ESTIMATE_INCINERATE=all): the notes quote just the damage per second, but in the 0.5 data
	-- the hidden hit range that Incinerate's ignite is calculated from sits at a constant 1.8x of that number at every
	-- level, so both probably come from one effectiveness value. This switch scales the hit range (and the ignited
	-- ground's) by the same ratio. Whether the game did so is NOT stated anywhere.
	if os.getenv("POB_ESTIMATE_INCINERATE") == "all" then
		local burn = { [9] = { old = 11.2, new = 39 }, [20] = { old = 57.6, new = 201.4 } }
		local ratios = { [9] = burn[9].new / burn[9].old, [20] = burn[20].new / burn[20].old }
		for setIndex, statSet in ipairs(getSkill("IncineratePlayer").statSets) do
			for column, name in ipairs(statSet.stats) do
				if name == "spell_minimum_base_fire_damage" or name == "spell_maximum_base_fire_damage" then
					for level, row in pairs(statSet.levels) do
						row[column] = round(row[column] * ratioAt(ratios, level))
					end
				end
			end
		end
		table.insert(applied, "UPPER BOUND: Incinerate hit and ignite base scaled with its damage per second (assumption)")
	end

	-- notes 706-707, 709: Explosive Concoction 17-25 fire at level 1 (was 14-21) to 461-691 at level 20 (was 384-576);
	-- 100-408% added attack damage effectiveness (was 70-185%); radius 2 metres (was 1.8).
	-- Path of Building applies that percentage to the whole hit, base fire included; the notes' wording
	-- ("Added Attack Damage effectiveness") may mean it only scales added damage. Unverified.
	scaleStat("Explosive Concoction base fire minimum (notes 706)", "ExplosiveConcoctionPlayer", 1, "main_hand_weapon_minimum_fire_damage", {
		[1] = { old = 14, new = 17 }, [20] = { old = 384, new = 461 },
	})
	scaleStat("Explosive Concoction base fire maximum (notes 706)", "ExplosiveConcoctionPlayer", 1, "main_hand_weapon_maximum_fire_damage", {
		[1] = { old = 21, new = 25 }, [20] = { old = 576, new = 691 },
	})
	scaleLevelField("Explosive Concoction damage effectiveness (notes 707)", "ExplosiveConcoctionPlayer", "baseMultiplier", {
		[1] = { old = 0.7, new = 1.0 }, [20] = { old = 1.85, new = 4.08 },
	})
	setConstant("Explosive Concoction radius (notes 709)", "ExplosiveConcoctionPlayer", 1, "active_skill_base_area_of_effect_radius", 18, 20)

	-- notes 699-700, 703-704, 711: the other concoctions
	scaleLevelField("Shattering Concoction damage effectiveness (notes 699)", "ShatteringConcoctionPlayer", "baseMultiplier", {
		[1] = { old = 0.7, new = 0.9 }, [20] = { old = 1.85, new = 2.81 },
	})
	setLevelField("Shattering Concoction critical hit chance (notes 700)", "ShatteringConcoctionPlayer", "critChance", 11, 12)
	scaleLevelField("Fulminating Concoction damage effectiveness (notes 703)", "FulminatingConcoctionPlayer", "baseMultiplier", {
		[1] = { old = 0.7, new = 0.9 }, [20] = { old = 1.85, new = 2.81 },
	})
	setLevelField("Fulminating Concoction critical hit chance (notes 704)", "FulminatingConcoctionPlayer", "critChance", 8, 9)
	scaleLevelField("Bleeding Concoction damage effectiveness (notes 711)", "BleedingConcoctionPlayer", "baseMultiplier", {
		[1] = { old = 0.7, new = 0.7 }, [20] = { old = 1.85, new = 2.18 },
	})

	-- notes 1194: Controlled Destruction 30% more hit damage (was 25%)
	setConstant("Controlled Destruction (notes 1194)", "SupportControlledDestructionPlayer", 1, "support_controlled_destruction_spell_damage_+%_final", 25, 30)

	-- Ignite supports.
	-- notes 1251-1253: Ignite I/II/III have 30/40/50% more Flammability Magnitude (were 100/150/200) and their ignites
	-- deal damage 20/25/30% faster (Ignite III was 15%; I and II had none).
	setConstant("Ignite I flammability (notes 1251)", "SupportIgnitePlayer", 1, "support_ignition_chance_to_ignite_+%_final", 100, 30)
	addConstant("Ignite I faster ignites (notes 1251)", "SupportIgnitePlayer", 1, "faster_burn_%", 20)
	setConstant("Ignite II flammability (notes 1252)", "SupportIgnitePlayerTwo", 1, "support_ignition_chance_to_ignite_+%_final", 150, 40)
	addConstant("Ignite II faster ignites (notes 1252)", "SupportIgnitePlayerTwo", 1, "faster_burn_%", 25)
	setConstant("Ignite III flammability (notes 1253)", "SupportIgnitePlayerThree", 1, "support_ignition_chance_to_ignite_+%_final", 200, 50)
	setConstant("Ignite III faster ignites (notes 1253)", "SupportIgnitePlayerThree", 1, "faster_burn_%", 15, 30)
	-- notes 1319-1320: Searing Flame I 10% less hit damage (was 25%) and 50% more ignite magnitude (was 75%);
	-- Searing Flame II 20% less hit damage (was 30%) and 75% more ignite magnitude (was 100%).
	setConstant("Searing Flame I hit penalty (notes 1319)", "SupportDeadlyIgnitesPlayer", 1, "support_stronger_ignites_hit_damage_+%_final", -25, -10)
	setConstant("Searing Flame I ignite magnitude (notes 1319)", "SupportDeadlyIgnitesPlayer", 1, "support_stronger_ignites_ignite_effect_+%_final", 75, 50)
	setConstant("Searing Flame II hit penalty (notes 1320)", "SupportDeadlyIgnitesPlayerTwo", 1, "support_stronger_ignites_hit_damage_+%_final", -30, -20)
	setConstant("Searing Flame II ignite magnitude (notes 1320)", "SupportDeadlyIgnitesPlayerTwo", 1, "support_stronger_ignites_ignite_effect_+%_final", 100, 75)
	-- notes 1223: Eternal Flame I no longer has 25% less Flammability Magnitude; 75% increased ignite duration (was 100%)
	setConstant("Eternal Flame I duration (notes 1223)", "SupportIgniteDurationPlayer", 1, "ignite_duration_+%", 100, 75)
	setConstant("Eternal Flame I flammability penalty removed (notes 1223)", "SupportIgniteDurationPlayer", 1, "support_eternal_flame_chance_to_ignite_+%_final", -25, 0)
	-- notes 1336: Swift Affliction I and II also grant 30% more Damaging Ailment magnitude
	local damagingAilments = bit.bor(KeywordFlag.Bleed, KeywordFlag.Poison, KeywordFlag.Ignite)
	addBaseMod("Swift Affliction I ailment magnitude (notes 1336)", "SupportSwiftAfflictionPlayer", 1, mod("AilmentMagnitude", "MORE", 30, 0, damagingAilments))
	addBaseMod("Swift Affliction II ailment magnitude (notes 1336)", "SupportSwiftAfflictionPlayerTwo", 1, mod("AilmentMagnitude", "MORE", 30, 0, damagingAilments))
	-- notes 1286: Potent Exposure 30% increased Effect of Exposure (was 20%)
	setConstant("Potent Exposure (notes 1286)", "SupportPotentExposurePlayer", 1, "exposure_effect_+%", 20, 30)
	-- Not modelled: Frostfire (notes 1238, now scales with Freeze consumptions), the new supports Combustion and
	-- Searing Flame III (notes 1083, 1127, no text published), Wildfire's faster spread (notes 536).

	-- Plant skills. Entangle and Thrashing Vines have no damage change in the notes; the changes are to their supports.
	-- notes 1143: Accelerated Growth I explosion 3-5 physical at level 1 to 150-225 at level 20 (was 4-6 to 111-167)
	scaleStat("Accelerated Growth I explosion minimum (notes 1143)", "TriggeredExplosiveGrowthPlayer", 1, "spell_minimum_base_physical_damage", {
		[1] = { old = 4, new = 3 }, [20] = { old = 111, new = 150 },
	})
	scaleStat("Accelerated Growth I explosion maximum (notes 1143)", "TriggeredExplosiveGrowthPlayer", 1, "spell_maximum_base_physical_damage", {
		[1] = { old = 6, new = 5 }, [20] = { old = 167, new = 225 },
	})
	-- notes 1144: Accelerated Growth II is renamed Malignant Growth: 5-7 at level 1 to 225-338 at level 20 (was 4-6 to
	-- 111-167), no Blind, radius 2.5 metres (was 1.8), explodes after 3 seconds (was 1.2). The name is left as it is so
	-- that 0.5 builds still load.
	scaleStat("Malignant Growth explosion minimum (notes 1144)", "TriggeredExplosiveGrowthPlayerTwo", 1, "spell_minimum_base_physical_damage", {
		[1] = { old = 4, new = 5 }, [20] = { old = 111, new = 225 },
	})
	scaleStat("Malignant Growth explosion maximum (notes 1144)", "TriggeredExplosiveGrowthPlayerTwo", 1, "spell_maximum_base_physical_damage", {
		[1] = { old = 6, new = 7 }, [20] = { old = 167, new = 338 },
	})
	setConstant("Malignant Growth radius (notes 1144)", "TriggeredExplosiveGrowthPlayerTwo", 1, "active_skill_base_area_of_effect_radius", 18, 25)
	setConstant("Malignant Growth delay (notes 1144)", "TriggeredExplosiveGrowthPlayerTwo", 1, "support_explosive_growth_explosion_delay_X_ms", 1200, 3000)
	setConstant("Malignant Growth no longer blinds (notes 1144)", "TriggeredExplosiveGrowthPlayerTwo", 1, "global_chance_to_blind_on_hit_%", 100, 0)
	-- Blindside (notes 1171) and Branching Fissures (notes 1175) "can no longer be obtained". They are left in the data
	-- so 0.5 builds load; the run scripts switch them off in a build instead. Not modelled: the Impale rework (notes
	-- 546-548), Pin, and the Thrashing Vines cast speed change (notes 982).

	-- notes 535: base Ignite duration is 5 seconds (was 4)
	assert(data.misc.IgniteDurationBase == 4, "Estimate1_0: base ignite duration is not 4")
	data.gameConstants["BaseIgniteDuration"] = 5
	data.misc.IgniteDurationBase = 5
	table.insert(applied, "Base ignite duration 5 seconds (notes 535)")

	ESTIMATE_1_0 = ("ON, %d hand-applied changes"):format(#applied)
	data.estimate1_0 = applied
end
