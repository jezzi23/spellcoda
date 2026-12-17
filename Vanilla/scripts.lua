local _, sc = ...;

local spids                                         = sc.spids;
local class                                         = sc.class;
local classes                                       = sc.classes;
local powers                                        = sc.powers;
local spell_flags                                   = sc.spell_flags;

local lookups                                       = sc.lookups;

local dummy                                         = sc.utils.dummy;
local spell_lname                                   = sc.utils.spell_lname;
local class_misc_count                              = sc.utils.class_misc_count;
local combat_ratings                                = sc.utils.combat_ratings;
local cr_weights                                    = sc.scaling.cr_weights;

local stages                                        = sc.scripts.stages;
local on_talent                                     = sc.scripts.on_talent;
local on_equip                                      = sc.scripts.on_equip;
local on_buff                                       = sc.scripts.on_buff;
local on_ability                                    = sc.scripts.on_ability;
local on_set_bonus                                  = sc.scripts.on_set_bonus;
local tracked_buff                                  = sc.scripts.tracked_buff;

local effect_flags                                  = sc.calc.effect_flags;
local add_extra_effect                              = sc.calc.add_extra_effect;

if class == classes.priest then
    -- divine aegis (rune)
    on_equip(431622, {
        matches = function(spell)
            return bit.band(spell.flags, spell_flags.heal) ~= 0 and spell.direct;
        end,
        stage = stages.modifiers,
        run = function(stats, spell)
            local flags = bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod);
            local lname = sc.utils.spell_lname(sc.lookups.divine_aegis);
            local pct = 0.01 * sc.utils.dummy("divine_aegis_pct");
            add_extra_effect(stats, flags, 1.0, lname, pct);
            if spell.base_id == spids.penance then
                add_extra_effect(stats, bit.bor(flags, effect_flags.base_on_periodic_effect, effect_flags.is_periodic,
                                                effect_flags.shares_periodic_type), 1.0, lname, pct);
            end
        end,
    });
elseif class == classes.paladin then
    local function heals(spell)
        return bit.band(spell.flags, spell_flags.heal) ~= 0;
    end
    -- fanaticism (rune)
    on_equip(429142, {
        matches = function(spell)
            return heals(spell) and spell.direct;
        end,
        stage = stages.modifiers,
        run = function(stats)
            add_extra_effect(stats,
                             bit.bor(effect_flags.is_periodic, effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod),
                             1.0, spell_lname(lookups.fanaticism), 0.01 * dummy("fanaticism_pct"), 4, 3);
        end,
    });
    on_buff(lookups.sacred_shield, {
        unit = "friendly",
        abilities = { spids.flash_of_light },
        matches = heals,
        stage = stages.modifiers,
        run = function(stats)
            add_extra_effect(stats, effect_flags.is_periodic, 1.0, spell_lname(lookups.sacred_shield),
                             0.01 * dummy("sacred_shield_pct"), 12, 1);
        end,
    });
    -- wrath (rune), the melee crit of the character sheet
    on_equip(429139, {
        abilities = { spids.exorcism, spids.exorcism_2, spids.holy_shock, spids.holy_wrath, spids.holy_wrath_2, spids.consecration },
        matches = function(spell)
            return not heals(spell);
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            stats.extra_crit = stats.extra_crit + loadout.melee_crit + effects.raw.phys_crit_forced +
                0.01 * effects.raw.melee_crit_rating_flat / (loadout.cr_scaling * cr_weights[combat_ratings.CR_CRIT_MELEE]);
        end,
    });
    -- infusion of light (rune), refunds on both holy shocks
    on_equip(426065, {
        abilities = { spids.holy_shock },
        stage = stages.modifiers,
        run = function(stats)
            stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + stats.cost_actual;
        end,
    });
elseif class == classes.mage then
    -- burnout (rune)
    on_equip(412286, {
        matches = function(spell)
            -- not for wand shots, they are ranged attacks to procs
            return bit.band(spell.flags, bit.bor(spell_flags.heal, spell_flags.absorb)) == 0 and spell.direct and
                spell.base_id ~= sc.auto_wand_spell_id;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout)
            stats.resource_refund_mul_crit = stats.resource_refund_mul_crit - 0.01 * loadout.base_mana;
        end,
    });
    -- class_misc tracks freeze effects
    on_ability(spids.ice_lance, {
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            if sc.utils.class_misc_count(effects, 0) > 0 then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * 0.01 * sc.utils.dummy("ice_lance_frozen_pct");
            end
        end,
    });
    on_ability(spids.arcane_surge, {
        stage = stages.modifiers,
        reads = bit.lshift(1, powers.mana),
        run = function(stats, spell, loadout)
            stats.spell_dmg_mod_mul = stats.spell_dmg_mod_mul *
                (1.0 + 100*spell.direct.per_resource * loadout.resources[powers.mana] / loadout.resources_max[powers.mana]);
        end,
    });
    on_ability(spids.mana_shield, {
        stage = stages.result,
        run = function(stats, spell, loadout, effects, count, eval_flags, info)
            local drain_mod = 0.1 * sc.talents.talent_pts(effects, sc.talent_idx.improved_mana_shield);
            if sc.equipment.has_enchant(effects, sc.lookups.rune_advanced_warding) then
                drain_mod = drain_mod + 0.5;
            end
            stats.cost = stats.cost + 2 * info.min_noncrit_if_hit1 * (1.0 - drain_mod);
        end,
    });
elseif class == classes.druid then
    local function heals(spell)
        return bit.band(spell.flags, spell_flags.heal) ~= 0;
    end
    -- living seed (rune)
    on_equip(414677, {
        matches = function(spell)
            return heals(spell) and (spell.direct ~= nil or spell.base_id == spids.swiftmend);
        end,
        stage = stages.modifiers,
        run = function(stats)
            add_extra_effect(stats, bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod), 1.0,
                             spell_lname(lookups.living_seed), 0.01 * dummy("living_seed_pct"));
        end,
    });
    -- omen of clarity, mana spells only: season of discovery adds spells with a cast time, else only melee procs it
    local clearcast_spells, cost_cut = sc.scripts.clearcast_buff(16870);
    on_talent(16864, {
        abilities = clearcast_spells,
        matches = function(spell)
            return bit.band(sc.game_mode, sc.game_modes.season_of_discovery) ~= 0 and
                bit.band(spell.flags, spell_flags.instant) == 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            stats.clearcast_p = stats.clearcast_p + cost_cut * 0.1 * pts;
        end,
    });
elseif class == classes.shaman then
    -- overload (rune)
    on_equip(408438, {
        abilities = { spids.chain_heal, spids.chain_lightning, spids.healing_wave, spids.lightning_bolt, spids.lava_burst },
        stage = stages.modifiers,
        run = function(stats)
            add_extra_effect(stats, 0, 0.01 * dummy("lightning_overload_chance"), spell_lname(lookups.lightning_overload), 0.5);
        end,
    });
    -- ancestral awakening (rune)
    on_equip(425858, {
        abilities = { spids.healing_wave, spids.lesser_healing_wave },
        stage = stages.modifiers,
        run = function(stats)
            add_extra_effect(stats, bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod), 1.0,
                             spell_lname(lookups.ancestral_awakening), 0.01 * dummy("ancestral_awakening_pct"));
        end,
    });
    -- relief of the ten storms, crits trigger water shield
    local water_shield = tracked_buff(lookups.water_shield, "player");
    on_set_bonus(1816, 2, {
        matches = function(spell)
            return spell.direct ~= nil;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            if water_shield(effects) > 0 then
                stats.resource_refund_mul_crit = stats.resource_refund_mul_crit +
                    0.01 * dummy("water_shield_mana_pct") * loadout.resources_max[powers.mana];
            end
        end,
    });
elseif class == classes.warlock then
    -- dance of the wicked (rune)
    on_equip(412798, {
        matches = function(spell)
            return spell.direct ~= nil;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout)
            stats.resource_refund_mul_crit = stats.resource_refund_mul_crit +
                0.01 * dummy("dance_of_the_wicked_mana_pct") * loadout.resources_max[powers.mana];
        end,
    });
    -- soul siphon (rune)
    local function siphoned(effects, pct)
        return 1.0 + 0.01 * pct * math.min(3, class_misc_count(effects, 0));
    end
    on_equip(403511, {
        abilities = { spids.drain_soul },
        stage = stages.modifiers,
        reads = sc.loadouts.loadout_changes.enemy_hp,
        run = function(stats, spell, loadout, effects)
            local pct = dummy("soul_siphon_pct");
            if loadout.enemy_hp_perc and loadout.enemy_hp_perc <= 0.01 * dummy("soul_siphon_execute_health_pct") then
                pct = dummy("soul_siphon_execute_pct");
            end
            stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * siphoned(effects, pct);
        end,
    });
    on_equip(403511, {
        abilities = { spids.drain_life, spids.drain_life_2 },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * siphoned(effects, dummy("soul_siphon_pct"));
        end,
    });
    -- corrupted nemesis
    on_set_bonus(1820, 6, {
        abilities = { spids.shadow_bolt },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * (1.0 + 0.01 * math.min(
                dummy("t2_warlock_damage_6p_max_pct"), dummy("t2_warlock_damage_6p_pct") * class_misc_count(effects, 1)));
        end,
    });
elseif class == classes.warrior then
    -- unbridled wrath, white swings only (its proc mask)
    on_talent(12322, {
        abilities = { sc.auto_attack_spell_id },
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            stats.resource_refund_mul_hit = stats.resource_refund_mul_hit +
                0.01 * dummy("unbridled_wrath_chance", pts) * 0.1 * dummy("unbridled_wrath_rage");
        end,
    });
end
