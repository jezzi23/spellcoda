local _, sc = ...;

local spids                                         = sc.spids;
local class                                         = sc.class;
local classes                                       = sc.classes;
local config                                        = sc.config;

local dummy                                         = sc.utils.dummy;

local stages                                        = sc.scripts.stages;
local on_talent                                     = sc.scripts.on_talent;
local on_ability                                    = sc.scripts.on_ability;
local on_buff                                       = sc.scripts.on_buff;
local tracked_buff                                  = sc.scripts.tracked_buff;

if class == classes.paladin then
    -- light's grace
    on_talent(31833, {
        abilities = { spids.holy_light },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            if config.settings.general_proc_buffs == config.proc_buffs.averaged then
                stats.extra_cast_time_flat = stats.extra_cast_time_flat - pts * 0.5/3;
            end
        end,
    });
elseif class == classes.mage then
    -- molten fury
    on_talent(31679, {
        stage = stages.modifiers,
        reads = sc.loadouts.loadout_changes.enemy_hp,
        run = function(stats, spell, loadout, effects)
            local vuln = effects.mul.ability.thp_based_vuln_mod[spell.base_id];
            if vuln and loadout.enemy_hp_perc <= 0.2 then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * vuln;
            end
        end,
    });
    -- class_misc tracks freeze effects
    on_ability(spids.ice_lance, {
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            if sc.utils.class_misc_count(effects, 0) > 0 then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * 3;
            end
        end,
    });
    on_ability(spids.mana_shield, {
        stage = stages.result,
        run = function(stats, spell, loadout, effects, count, eval_flags, info)
            local drain_mod = 0.1 * sc.talents.talent_pts(effects, sc.talent_idx.improved_mana_shield);
            stats.cost = stats.cost + 2 * info.min_noncrit_if_hit1 * (1.0 - drain_mod);
        end,
    });
elseif class == classes.druid then
    -- tree of life's aura on the target
    local tree_of_life_aura = tracked_buff(34123, "friendly");
    on_buff(spids.tree_of_life, {
        unit = "player",
        matches = function(spell)
            return bit.band(spell.flags, sc.spell_flags.heal) ~= 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            if tree_of_life_aura(effects) > 0 then
                stats.extra_spell_power = stats.extra_spell_power +
                    0.01 * dummy("tree_of_life_spirit_pct") *
                    (loadout.stats[sc.attr.spirit] + effects.by_attr.stat_flat[sc.attr.spirit]);
            end
        end,
    });
elseif class == classes.warlock then
    -- soul siphon, class_misc counts every warlock's affliction effects on the target, drain life adds itself
    on_talent(17804, {
        abilities = { spids.drain_life },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            local drained = math.min(dummy("soul_siphon_max", pts),
                                     dummy("soul_siphon_pct", pts) * (1 + effects.raw.class_misc));
            stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * (1 + 0.01 * drained);
        end,
    });
elseif class == classes.rogue then
    -- quick recovery
    on_talent(31244, {
        matches = function(spell)
            return bit.band(spell.flags, bit.bor(sc.spell_flags.finishing_move_dmg, sc.spell_flags.finishing_move_dur)) ~= 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            stats.refunded_on_fail = stats.refunded_on_fail + 0.01 * dummy("quick_recovery_pct", pts);
        end,
    });
    -- dirty deeds, below 35% health from its description
    on_talent(14082, {
        stage = stages.modifiers,
        reads = sc.loadouts.loadout_changes.enemy_hp,
        run = function(stats, spell, loadout, effects)
            local vuln = effects.mul.ability.thp_based_vuln_mod[spell.base_id];
            if vuln and loadout.enemy_hp_perc <= 0.35 then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * vuln;
            end
        end,
    });
    -- combat potency
    on_talent(35541, {
        abilities = { sc.auto_attack_spell_id },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts, eval_flags)
            if bit.band(eval_flags, sc.calc.evaluation_flags.isolate_oh) ~= 0 and effects.raw.wpn_delay_oh > 0 then
                stats.resource_refund_mul_hit = stats.resource_refund_mul_hit +
                    0.01 * dummy("combat_potency_chance") * pts * dummy("combat_potency_energy");
            end
        end,
    });
elseif class == classes.warrior then
    -- unbridled wrath, white swings only (its proc mask), 3 per minute per point, unconfirmed (wowsims tbc)
    on_talent(12322, {
        abilities = { sc.auto_attack_spell_id },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts, eval_flags)
            local wpn_speed = effects.raw.wpn_delay_oh;
            if bit.band(eval_flags, sc.calc.evaluation_flags.isolate_oh) == 0 then
                wpn_speed = select(3, sc.calc.mh_weapon(loadout, effects));
            end
            stats.resource_refund_mul_hit = stats.resource_refund_mul_hit +
                3 * pts * wpn_speed / 60 * 0.1 * dummy("unbridled_wrath_rage");
        end,
    });
elseif class == classes.hunter then
    -- thrill of the hunt
    on_talent(34497, {
        matches = function(spell)
            return spell.direct ~= nil and bit.band(spell.flags, sc.spell_flags.requires_ranged_slot) ~= 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            stats.resource_refund_mul_crit = stats.resource_refund_mul_crit +
                0.01 * dummy("thrill_of_the_hunt_chance", pts) * 0.4 * stats.original_base_cost;
        end,
    });
end
