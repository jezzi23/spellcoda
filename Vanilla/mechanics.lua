local _, sc = ...;

local attr                                          = sc.attr;
local spells                                        = sc.spells;
local spids                                         = sc.spids;
local schools                                       = sc.schools;
local class                                         = sc.class;
local classes                                       = sc.classes;
local powers                                        = sc.powers;
local spell_flags                                   = sc.spell_flags;
local comp_flags                                    = sc.comp_flags;
local lookups                                       = sc.lookups;
local config                                        = sc.config;

local auto_attack_spell_id                          = sc.auto_attack_spell_id;

local spell_lname                                   = sc.utils.spell_lname;
local dummy_value                                   = sc.utils.dummy_value;

local num_set_pieces                                = sc.equipment.num_set_pieces;
local has_enchant                                   = sc.equipment.has_enchant;
local talent_pts                                    = sc.talents.talent_pts;
local talent_idx                                    = sc.talent_idx;

local effect_flags                                  = sc.calc.effect_flags;
local add_extra_effect                              = sc.calc.add_extra_effect;
local get_buff                                      = sc.buffs.get_buff;
local get_buff_by_lname                             = sc.buffs.get_buff_by_lname;

---------------------------------------------------------------------------------------------------
local mechanics = {};
-- Vanilla specific behaviour uncompatible with other version
mechanics.gcd = 1.5;
mechanics.gcd_min = 1.5;
mechanics.haste_reduces_gcd = true;
mechanics.gcd_uses_cast_haste = false;
mechanics.deep_wounds_sheet_damage = true;
mechanics.ignite_double_dips = true;


local class_stats_spell = (function()
    if class == classes.warrior then
        return function(anycomp, bid, stats, spell, loadout, effects)
        end
    elseif class == classes.paladin then
        return function(anycomp, bid, stats, spell, loadout, effects)
            if bit.band(spell.flags, spell_flags.heal) ~= 0 then

                if bid == spids.holy_light and spell.rank < 4 then
                    local bol_hl_val = nil;
                    local bol = get_buff_by_lname(loadout, loadout.friendly_towards, lookups.bol_lname, false) or
                                get_buff_by_lname(loadout, loadout.friendly_towards, lookups.greater_bol_lname, false);
                    if bol then
                        bol_hl_val = sc.friendly_buffs[bol][1][sc.aura_idx_value];
                    end

                    if bol_hl_val then
                        stats.effect_mod_flat = stats.effect_mod_flat
                            - bol_hl_val * lookups.bol_rank_to_hl_coef_subtract[spell.rank];
                    end
                end

                -- illumination
                local pts = talent_pts(effects, talent_idx.illumination);
                if pts ~= 0 then
                    stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + pts * 0.2 * stats.original_base_cost;
                end

                if has_enchant(effects, lookups.rune_fanaticism) and spell.direct then
                    add_extra_effect(
                        stats,
                        bit.bor(effect_flags.is_periodic, effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod),
                        1.0,
                        spell_lname(lookups.fanaticism),
                        0.01*dummy_value(lookups.fanaticism, 1),
                        4,
                        3
                        );
                end
                if bid == spids.flash_of_light and get_buff(loadout, loadout.friendly_towards, lookups.sacred_shield, false) then
                    add_extra_effect(stats,
                        effect_flags.is_periodic,
                        1.0,
                        spell_lname(lookups.sacred_shield),
                        0.01*dummy_value(lookups.sacred_shield, 2),
                        12,
                        1);
                end
            else
                if has_enchant(effects, lookups.rune_wrath) then
                    stats.extra_crit = stats.extra_crit + loadout.melee_crit;
                end
                if has_enchant(effects, lookups.rune_infusion_of_light) and bid == spids.holy_shock then
                    stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + stats.cost_actual;
                end
            end
        end
    elseif class == classes.hunter then
        return function(anycomp, bid, stats, spell, loadout, effects)
        end
    elseif class == classes.rogue then
        return function(anycomp, bid, stats, spell, loadout, effects)
            if bid == spids.mutilate and effects.raw.class_misc ~= 0 then
                -- class_misc counts poisons on the target, 20% from the rune's tooltip
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * 1.2;
            end
        end
    elseif class == classes.priest then
        return function(anycomp, bid, stats, spell, loadout, effects)
            if bit.band(spell_flags.heal, spell.flags) ~= 0 then
                if has_enchant(effects, lookups.rune_divine_aegis) then
                    if spell.direct then
                        local aegis_flags = bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod);
                        add_extra_effect(stats,
                            aegis_flags,
                            1.0,
                            spell_lname(lookups.divine_aegis),
                            0.01*dummy_value(lookups.divine_aegis, 0)
                        );
                        if bid == spids.penance then
                            aegis_flags = bit.bor(aegis_flags, effect_flags.base_on_periodic_effect, effect_flags.is_periodic, effect_flags.shares_periodic_type);
                            add_extra_effect(stats,
                                aegis_flags,
                                1.0,
                                spell_lname(lookups.divine_aegis),
                                0.01*dummy_value(lookups.divine_aegis, 0)
                            );
                        end
                    end
                end
            end
        end
    elseif class == classes.shaman then
        return function(anycomp, bid, stats, spell, loadout, effects)

            -- shaman clearcast
            if bit.band(spell.flags, bit.bor(spell_flags.heal, spell_flags.absorb)) == 0 then
                -- clearcast
                local pts = talent_pts(effects, talent_idx.elemental_focus);
                if pts ~= 0 then
                    stats.clearcast_p = stats.clearcast_p + 0.1;
                end
            end

            if num_set_pieces(effects, 1816) >= 2 and spell.direct and get_buff(loadout, "player", lookups.water_shield, true) then

                stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + 0.01*dummy_value(408511, 0) * loadout.resources_max[powers.mana];
            end
            if has_enchant(effects, lookups.rune_overload) and
                   (bid == spids.chain_heal or
                    bid == spids.chain_lightning or
                    bid == spids.healing_wave or
                    bid == spids.lightning_bolt or
                    bid == spids.lava_burst) then

                sc.calc.add_extra_effect(
                    stats,
                    0,
                    2*0.01*dummy_value(lookups.lightning_overload, 0),
                    spell_lname(lookups.lightning_overload),
                    0.5
                );
            end
            if bid == spids.healing_wave or
                bid == spids.lesser_healing_wave or
                bid == spids.riptide then
                if num_set_pieces(effects, 207) >= 5 or num_set_pieces(effects, 1713) >= 4 then
                    stats.resource_refund = stats.resource_refund + 0.25 * 0.35 * stats.original_base_cost;
                end
                if has_enchant(effects, lookups.rune_ancestral_awakening) then
                    add_extra_effect(
                        stats,
                        bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod),
                        1.0,
                        spell_lname(lookups.ancestral_awakening),
                        0.01*dummy_value(lookups.ancestral_awakening, 0)
                    );
                end
            end

        end
    elseif class == classes.mage then
        return function(anycomp, bid, stats, spell, loadout, effects)

            if bit.band(spell.flags, bit.bor(spell_flags.heal, spell_flags.absorb)) == 0 then
                if has_enchant(effects, lookups.rune_burnout) and spell.direct then
                    stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + 0.01 * loadout.base_mana;
                end

                if num_set_pieces(effects, 1807) >= 6 and bid == spids.fireball then
                    add_extra_effect(stats,
                        effect_flags.is_periodic,
                        1.0,
                        spell_lname(lookups.t2_mage_damage_6p),
                        0.01*dummy_value(lookups.t2_mage_damage_6p, 0),
                        4,
                        2);
                end

                if num_set_pieces(effects, 1808) >= 2 and bid == spids.arcane_missiles then
                    stats.resource_refund = stats.resource_refund + 0.5 * stats.original_base_cost;
                end
                if bid == spids.arcane_surge then
                    stats.spell_dmg_mod_mul = stats.spell_dmg_mod_mul *
                        (1.0 + 100*spell.direct.per_resource * loadout.resources[powers.mana] / loadout.resources_max[powers.mana]);
                end

                -- shatter against frozen targets, class_misc tracks freeze effects
                if effects.raw.class_misc > 0 then
                    if bid == spids.ice_lance then
                        stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * 0.01 * dummy_value(400640, 1);
                    end
                    stats.extra_crit = talent_pts(effects, talent_idx.shatter) * 0.1;
                end
            end
        end
    elseif class == classes.warlock then
        return function(anycomp, bid, stats, spell, loadout, effects)
            if has_enchant(effects, lookups.rune_dance_of_the_wicked) and spell.direct then
                stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + 0.02 * loadout.resources_max[powers.mana];
            end
            if has_enchant(effects, lookups.rune_soul_siphon) then
                if bid == spids.drain_soul and loadout.enemy_hp_perc and loadout.enemy_hp_perc <= 0.2 then
                    stats.target_vuln_mod_mul =
                        stats.target_vuln_mod_mul * math.min(2.5, 1.0 + 0.5 * effects.raw.class_misc);
                elseif bid == spids.drain_soul or bid == spids.drain_life or bid == spids.drain_life_2 then
                    stats.target_vuln_mod_mul =
                        stats.target_vuln_mod_mul * math.min(1.18, 1.0 + 0.06 * effects.raw.class_misc);
                end
            end
            if bid == spids.shadow_bolt and num_set_pieces(effects, 1820) >= 6 then
                stats.target_vuln_mod_mul =
                    stats.target_vuln_mod_mul * math.min(1.3, 1.1 + 0.05 * effects.raw.class_misc);
            end
        end
    elseif class == classes.druid then
        return function(anycomp, bid, stats, spell, loadout, effects)
            if bit.band(spell.flags, spell_flags.heal) ~= 0 then

                if bid == spids.lifebloom then
                    stats.resource_refund_mul_hit = stats.resource_refund + 0.5 * stats.cost_actual;
                end

                if has_enchant(effects, lookups.rune_living_seed) then
                    if spell.direct or bid == spids.swiftmend then
                        add_extra_effect(stats,
                                         bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod),
                                         1.0, spell_lname(lookups.living_seed), 0.01 * dummy_value(lookups.living_seed, 0));
                    end
                end
                if bid == spids.nourish and
                    (get_buff_by_lname(loadout, loadout.friendly_towards, lookups.rejuvenation_lname, false, true) or
                    get_buff_by_lname(loadout, loadout.friendly_towards, lookups.regrowth_lname, false, true) or
                    get_buff_by_lname(loadout, loadout.friendly_towards, lookups.lifebloom_lname, false, true) or
                    get_buff_by_lname(loadout, loadout.friendly_towards, lookups.wild_growth_lname, false, true)) then

                    stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * 1.2;
                end
                if num_set_pieces(effects, 1835) >= 4 and
                    (bid == spids.healing_touch or bid == spids.nourish and bid == spids.regrowth or bid == spids.regrowth_2) then
                        add_extra_effect(
                            stats,
                            bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod),
                            1.0,
                            spell_lname(lookups.taq_druid_restoration_4p),
                            0.01*dummy_value(lookups.taq_druid_restoration_4p, 0));
                end
            else
                if num_set_pieces(effects, 1838) >= 4 and
                    (bid == spids.shred or bid == spids.ferocious_bite or bid == spids.mangle or bid == spids.mangle_2 or bid == spids.mangle_3) then
                        add_extra_effect(
                            stats,
                            bit.bor(effect_flags.is_periodic, effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod),
                            1.0,
                            spell_lname(lookups.taq_druid_feral_4p),
                            0.01*dummy_value(lookups.taq_druid_feral_4p, 0),
                            4,
                            1
                            );
                end
            end

            -- clearcast
            local pts = talent_pts(effects, talent_idx.omen_of_clarity);
            if pts and pts ~= 0 then
                if anycomp.school1 == schools.physical then
                    stats.clearcast_p = stats.clearcast_p + 0.1*pts;

                elseif bit.band(sc.game_mode, sc.game_modes.season_of_discovery) ~= 0 and
                       bit.band(spell_flags.instant, spell.flags) == 0 then

                    stats.clearcast_p = stats.clearcast_p + 0.1*pts;
                end
            end

        end
    end
end)();

local special_abilities;
if class == classes.shaman then
    special_abilities = {
    };
elseif class == classes.priest then
    special_abilities = {
    };
--elseif class == classes.druid then
--    special_abilities = {
--    };
--elseif class == classes.warlock then
--    special_abilities = {
--    };
--elseif class == classes.paladin then
--    special_abilities = {
--    };
elseif class == classes.mage then
    special_abilities = {
        [spids.mana_shield] = function(spell, info, loadout, stats, effects)
            local pts = talent_pts(effects, talent_idx.improved_mana_shield);
            local drain_mod = 0.1 * pts;
            if has_enchant(effects, lookups.rune_advanced_warding) then
                drain_mod = drain_mod + 0.5;
            end
            stats.cost = stats.cost + 2 * info.min_noncrit_if_hit1 * (1.0 - drain_mod);
        end,
    };
--elseif class == classes.rogue then
--    special_abilities = {
--    };
--elseif class == classes.warrior then
--    special_abilities = {
--    };
--elseif class == classes.hunter then
--    special_abilities = {
--    };
else
    special_abilities = {};
end

local class_cast_time = (function()
    if class == classes.druid then
        return function(bid, spell, stats, cast_time, gcd, loadout, effects)
            if config.settings.general_average_proc_effects and
                talent_pts(effects, talent_idx.natures_grace) ~= 0 and
                spell.direct and
                bit.band(spell.flags, bit.bor(spell_flags.instant, spell_flags.channel)) == 0 then

                if bid == spids.wrath then
                    gcd = gcd - 0.5;
                end

                cast_time = (1.0 - stats.crit) * cast_time + stats.crit * (math.max(gcd, cast_time-0.5));
            end
            return cast_time, gcd;
        end
    else
        return function(bid, spell, stats, cast_time, gcd, loadout, effects)
            return cast_time, gcd;
        end
    end
end)();

local function stats_glance(stats, bid, loadout)
    if bid ~= auto_attack_spell_id then
        return 0.0, 0.0, 0.0;
    end
    local glance_p = 0.1 + (loadout.target_lvl*5 - math.min(loadout.lvl*5, stats.attack_skill)) * 0.02;
    local glance_min =
        math.max(0.01, math.min(0.91, 1.3 - 0.05*(loadout.target_defense-stats.attack_skill)))
    local glance_max =
        math.max(0.2, math.min(0.99, 1.3 - 0.03*(loadout.target_defense-stats.attack_skill)))

    return math.max(0.0, math.min(1.0, glance_p)), glance_min, glance_max;
end

local function caster_coef_multiplier(slvl, mlvl, clvl)
    return 1;
end

-- loadout_changes bits the mechanics in this file read for a spell
local function changing_reads(spell, effects)
    if class == classes.mage and spell.base_id == spids.arcane_surge then
        return bit.lshift(1, powers.mana);
    end
    if class == classes.warlock and spell.base_id == spids.drain_soul and
        has_enchant(effects, lookups.rune_soul_siphon) then
        return sc.loadouts.loadout_changes.enemy_hp;
    end
    return 0;
end

-- rage from dealing damage, 7.5 d / c, unconfirmed (warrior compendium from a blue post, wowsims classic, WarriorSim)
local function white_swing_rage(stats, dmg, wpn_speed, oh, loadout, effects)
    local lvl = loadout.lvl;
    if stats.hit > 0 then
        -- unconfirmed, dodged and parried swings give 75% of a hit's rage (WarriorSim, ClassicSim)
        dmg = dmg + 0.75 * (stats.dodge + stats.parry) * dmg / stats.hit;
    end
    local rage = 7.5 * dmg / (0.0091107836 * lvl * lvl + 3.225598133 * lvl + 4.2652911);
    if class == classes.warrior then
        rage = rage + stats.hit * 0.08 * talent_pts(effects, talent_idx.unbridled_wrath) * 0.1 * dummy_value(12964, 0);
    end
    return rage;
end

--------------------------------------------------------------------------------
mechanics.client_class_stats_spell          = class_stats_spell;
mechanics.client_special_abilities          = special_abilities;
mechanics.client_class_cast_time           = class_cast_time;
mechanics.stats_glance                      = stats_glance;
mechanics.caster_coef_multiplier            = caster_coef_multiplier;
mechanics.client_changing_reads             = changing_reads;
mechanics.client_white_swing_rage           = white_swing_rage;

sc.mechanics = mechanics;

