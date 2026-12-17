-- what turns a script on, by spell id (a set bonus by set id), and the count its run function gets:
--   on_talent(id)     the talent, by its first rank     points
--   on_equip(id)      item or enchant effect            times equipped
--   on_passive(id)    passive spell the player knows    1
--   on_set_bonus(set_id, pieces)                        1
--   on_buff(id)       buff on unit: "player", "friendly" or "hostile" (own = true: only the player's)     stacks
--                     all ranks of the player's own spells, else only that id (tracked_buff can count one rank)
--   on_ability(id)    always, for the ability itself    1
-- which spells it is for: abilities = { base ids } or matches = function(spell), neither for every spell.
-- matches may only read the spell's data, its result is kept.
-- when it runs: stage, by what is already worked out.
-- what it does: run(stats, spell, loadout, effects, count, eval_flags, info), info only in the result stage.
-- reads: loadout_changes bits the script depends on.
local _, sc = ...;

local stages = {
    modifiers = 1, -- before hit, crit and the spell's modifiers
    crit      = 2, -- hit and crit are final
    cast_time = 3, -- stats.cast_time and stats.gcd can be changed
    cost      = 4, -- cast time final, before the average cost (stats.clearcast_p)
    result    = 5, -- the spell's expectation is final
};

local scripts = {};
local all = {};
local unknown_talents = {};

local function add(id, script, count)
    -- the client does not have it
    if not id then
        return;
    end
    script.id = id;
    script.count = count;
    if script.abilities then
        script.is_for = {};
        for _, bid in pairs(script.abilities) do
            script.is_for[bid] = true;
        end
    end
    table.insert(all, script);
end

-- puts a count of the effect in effects.scripted, wherever the effect is applied or undone
local marked = { equip = {}, passive = {}, player = {}, friendly = {}, hostile = {} };
local function mark(from, key, id, flags, tables)
    if marked[from][key..":"..id] then
        return;
    end
    marked[from][key..":"..id] = true;
    for _, t in ipairs(tables) do
        t[id] = t[id] or {};
        table.insert(t[id], { "scripted", from, 1, { key }, flags, -1 });
    end
end

local talent_idx_by_id = {};
for idx, ranks in pairs(sc.talent_ranks or {}) do
    talent_idx_by_id[ranks[1]] = idx;
end
for tree, nodes in pairs(sc.talent_nodes or {}) do
    for i, node_id in pairs(nodes) do
        talent_idx_by_id[sc.node_id_to_spell_id[node_id]] = tree*100 + i;
    end
end

local function on_talent(id, script)
    local idx = talent_idx_by_id[id];
    if not idx then
        table.insert(unknown_talents, id);
    end
    add(idx and id, script, function(effects)
        return effects.talent_pts[idx] or 0;
    end);
end

local function on_equip(id, script)
    script.equip = true;
    mark("equip", id, id, 0, { sc.item_effects, sc.enchant_effects });
    add(id, script, function(effects)
        return effects.scripted.equip[id] or 0;
    end);
end

local function on_passive(id, script)
    mark("passive", id, id, 0, { sc.passives });
    add(id, script, function(effects)
        return effects.scripted.passive[id] or 0;
    end);
end

local client_sets = {};
for _, set_id in pairs(sc.set_items) do
    client_sets[set_id] = true;
end
-- set id -> { pieces, key }, for what an item comparison says about set bonuses
local set_bonuses = {};
local function on_set_bonus(set_id, pieces, script)
    if not client_sets[set_id] then
        return;
    end
    local key = set_id..":"..pieces;
    set_bonuses[set_id] = set_bonuses[set_id] or {};
    table.insert(set_bonuses[set_id], { pieces, key });
    add(key, script, function(effects)
        return (sc.equipment.num_set_pieces(effects, set_id) >= pieces and 1) or 0;
    end);
end

-- the key in effects.scripted[unit] that counts the stacks of a buff on "player", "friendly" or "hostile", own: only
-- the player's, rank_only: only this id, not the other ranks of its spell; key: count it under that key instead
local function track_buff(id, unit, own, rank_only, key)
    -- any caster's and the player's own are counted apart
    key = key or (own and -id) or id;
    local ranks = sc.rank_seqs[id] or { id };
    if rank_only then
        if type(key) == "number" then
            key = key..":rank";
        end
        ranks = { id };
    end
    local flags = (own and sc.aura_flags.requires_ownership) or 0;
    for _, rank_id in pairs(ranks) do
        local t = sc[unit.."_buffs"];
        if unit == "player" and sc.class_buffs[rank_id] then
            t = sc.class_buffs;
        end
        mark(unit, key, rank_id, flags, { t });
    end
    return key;
end

-- function(effects) giving the stacks of a buff, as track_buff counts them
local function tracked_buff(id, unit, own, rank_only)
    local key = track_buff(id, unit, own, rank_only);
    return function(effects)
        return effects.scripted[unit][key] or 0;
    end
end

local function on_buff(id, script)
    add(id, script, id and tracked_buff(id, script.unit, script.own));
end

local function on_ability(id, script)
    script.abilities = script.abilities or { id };
    add(id, script, function()
        return 1;
    end);
end

-- the mana spells a clearcasting buff makes cheaper (no averaged clearcasts for rage and energy), the share of the cost
-- it takes off and its charges; mage's is -1000%, so increases added to it still leave nothing to pay
local function clearcast_buff(id)
    local spells, cut = {}, 0;
    for _, e in ipairs(sc.class_buffs[id] or {}) do
        if e[2] == "cost_mod" then
            cut = math.min(1.0, -e[3]);
            for _, bid in ipairs(e[4]) do
                if sc.spells[bid] and sc.spells[bid].power_type == sc.powers.mana then
                    table.insert(spells, bid);
                end
            end
        end
    end
    return spells, cut, (sc.aura_info[id] and sc.aura_info[id].charges) or 1;
end

-- scripts.modifiers[spell], scripts.crit[spell], ...: the stage's scripts for a spell, whether they are on or not, false
-- when it has none. Made on the first read, so a spell without scripts costs one lookup per stage.
for name, stage in pairs(stages) do
    scripts[name] = setmetatable({}, {
        __index = function(lists, spell)
            local list = false;
            for _, script in ipairs(all) do
                if script.stage == stage and
                    (not script.is_for or script.is_for[spell.base_id]) and
                    (not script.matches or script.matches(spell)) then
                    list = list or {};
                    table.insert(list, script);
                end
            end
            lists[spell] = list;
            return list;
        end
    });
end

local function run(list, stats, spell, loadout, effects, eval_flags, info)
    for i = 1, #list do
        local script = list[i];
        local count = script.count(effects);
        if count > 0 then
            script.run(stats, spell, loadout, effects, count, eval_flags, info);
        end
    end
end

-- loadout_changes bits the active scripts of a spell depend on
local function changing_reads(spell, effects)
    local reads = 0;
    for name in pairs(stages) do
        for _, script in ipairs(scripts[name][spell] or {}) do
            if script.reads and script.count(effects) > 0 then
                reads = bit.bor(reads, script.reads);
            end
        end
    end
    return reads;
end

scripts.all                         = all;
scripts.unknown_talents             = unknown_talents;
scripts.stages                      = stages;
scripts.on_talent                   = on_talent;
scripts.on_equip                    = on_equip;
scripts.on_passive                  = on_passive;
scripts.on_set_bonus                = on_set_bonus;
scripts.set_bonuses                 = set_bonuses;
scripts.on_buff                     = on_buff;
scripts.on_ability                  = on_ability;
scripts.track_buff                  = track_buff;
scripts.tracked_buff                = tracked_buff;
scripts.clearcast_buff              = clearcast_buff;
scripts.run                         = run;
scripts.changing_reads              = changing_reads;

sc.scripts = scripts;

---------------------------------------------------------------------------------------------------
local schools                                       = sc.schools;
local class                                         = sc.class;
local classes                                       = sc.classes;
local spids                                         = sc.spids;
local dummy                                         = sc.utils.dummy;
local effect_flags                                  = sc.calc.effect_flags;
local add_extra_effect                              = sc.calc.add_extra_effect;
local config                                        = sc.config;
local L                                             = sc.L;

if class == classes.mage then
    local function harmful(spell)
        return bit.band(spell.flags, bit.bor(sc.spell_flags.heal, sc.spell_flags.absorb)) == 0;
    end
    -- arcane concentration
    local clearcast_spells, cost_cut = clearcast_buff(12536);
    on_talent(11213, {
        abilities = clearcast_spells,
        stage = stages.crit,
        run = function(stats, spell, loadout, effects, pts)
            local hit = (spell.direct and stats.hit) or (1.0 - stats.miss_ot);
            stats.clearcast_p = stats.clearcast_p + cost_cut * 0.01 * dummy("arcane_concentration_chance", pts) * hit;
        end,
    });
    -- master of elements
    on_talent(29074, {
        matches = function(spell)
            return harmful(spell) and spell.direct and
                (spell.direct.school1 == schools.fire or spell.direct.school1 == schools.frost);
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + pts * 0.1 * stats.original_base_cost;
        end,
    });
    -- netherwind regalia
    on_set_bonus(210, 8, {
        abilities = { spids.frostbolt, spids.fireball, spids.frostfire_bolt },
        stage = stages.modifiers,
        run = function(stats)
            stats.becomes_instant_p = stats.becomes_instant_p + 0.1;
        end,
    });
    -- shatter, class_misc tracks freeze effects
    on_talent(11170, {
        matches = harmful,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            if sc.utils.class_misc_count(effects, 0) > 0 then
                stats.extra_crit = stats.extra_crit +
                    ((sc.dummy_values.shatter_crit and 0.01*dummy("shatter_crit", pts)) or pts*0.1);
            end
        end,
    });
    -- ignite
    on_talent(11119, {
        stage = stages.modifiers,
        matches = function(spell)
            -- a wand shot is a ranged attack to procs, Ignite is for harmful spells only (vmangos, cmangos-tbc)
            return harmful(spell) and spell.base_id ~= sc.auto_wand_spell_id and
                spell.direct and spell.direct.school1 == schools.fire;
        end,
        run = function(stats, spell, loadout, effects, pts)
            local ignite = (sc.dummy_values.ignite_pct and 0.01*dummy("ignite_pct", pts)) or pts*0.08;
            if sc.mechanics.ignite_double_dips then
                ignite = ignite * (effects.mul.by_school.dmg_mod[schools.fire] *
                    effects.mul.by_school.vuln_mod[schools.fire]);
            end
            add_extra_effect(
                stats,
                bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod, effect_flags.is_periodic),
                1.0,
                L["Ignite"],
                ignite,
                2,
                2
            );
        end,
    });
    -- tier 2 damage
    on_set_bonus(1807, 6, {
        abilities = { spids.fireball },
        stage = stages.modifiers,
        run = function(stats)
            add_extra_effect(stats, effect_flags.is_periodic, 1.0, sc.utils.spell_lname(sc.lookups.t2_mage_damage_6p),
                             0.01*dummy("t2_mage_damage_6p_pct"), 4, 2);
        end,
    });
    -- tier 2 healer
    on_set_bonus(1808, 2, {
        abilities = { spids.arcane_missiles },
        stage = stages.modifiers,
        run = function(stats)
            stats.resource_refund = stats.resource_refund + 0.5 * stats.original_base_cost;
        end,
    });
elseif class == classes.priest then
    -- vestments of faith
    on_set_bonus(525, 4, {
        abilities = { spids.greater_heal },
        stage = stages.modifiers,
        run = function(stats)
            add_extra_effect(stats, bit.bor(effect_flags.triggers_on_crit, effect_flags.use_flat), 1.0, L["Absorb"], 500);
        end,
    });
    -- tier 2 healer
    on_set_bonus(1812, 6, {
        abilities = { spids.circle_of_healing, spids.penance },
        matches = function(spell)
            return bit.band(spell.flags, sc.spell_flags.heal) ~= 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell)
            local lname = sc.utils.spell_lname(sc.lookups.t2_priest_healer_6p);
            local pct = 0.01*dummy("t2_priest_healer_6p_pct");
            add_extra_effect(stats, effect_flags.is_periodic, 1.0, lname, pct, 5, 3);
            if spell.base_id == spids.penance then
                add_extra_effect(stats, bit.bor(effect_flags.base_on_periodic_effect, effect_flags.is_periodic), 1.0,
                                 lname, pct, 5, 3);
            end
        end,
    });
    -- mana burn, 0.5 damage per mana
    on_ability(spids.mana_burn, {
        stage = stages.modifiers,
        run = function(stats)
            stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * 0.5;
        end,
    });
elseif class == classes.paladin then
    -- illumination, Vanilla gives the whole base cost back
    on_talent(20210, {
        matches = function(spell)
            return bit.band(spell.flags, sc.spell_flags.heal) ~= 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            local chance = 0.01 * dummy("illumination_chance", pts);
            local share = (sc.dummy_values.illumination_mana_pct and 0.01 * dummy("illumination_mana_pct", pts)) or 1.0;
            stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + chance * share * stats.original_base_cost;
        end,
    });
    -- blessing of light, holy light below rank 4 gets less of it
    if spids.blessing_of_light then
        local penalty = { 1.0 - (1 - (20 - 1) * 0.0375) * 2.5 / 3.5, 1.0 - 0.4, 1.0 - 0.7 };
        local blessings = {};
        for _, base_id in ipairs({ spids.blessing_of_light, spids.greater_blessing_of_light }) do
            for _, id in ipairs(sc.rank_seqs[base_id]) do
                table.insert(blessings, { id, tracked_buff(id, "friendly", false, true) });
            end
        end
        on_ability(spids.holy_light, {
            matches = function(spell)
                return penalty[spell.rank] ~= nil;
            end,
            stage = stages.modifiers,
            run = function(stats, spell, loadout, effects)
                for _, blessing in ipairs(blessings) do
                    local stacks = blessing[2](effects);
                    if stacks > 0 then
                        stats.effect_mod_flat = stats.effect_mod_flat -
                            stacks * sc.friendly_buffs[blessing[1]][1][sc.aura_idx_value] * penalty[spell.rank];
                    end
                end
            end,
        });
    end
elseif class == classes.druid then
    local function heals(spell)
        return bit.band(spell.flags, sc.spell_flags.heal) ~= 0;
    end
    -- dreamwalker raiment
    on_set_bonus(521, 8, {
        stage = stages.modifiers,
        abilities = { spids.healing_touch, spids.nourish },
        run = function(stats)
            stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + 0.3 * stats.original_base_cost;
        end,
    });
    -- cenarion bounty
    on_set_bonus(1700, 4, {
        stage = stages.modifiers,
        abilities = { spids.healing_touch, spids.nourish },
        run = function(stats)
            stats.resource_refund = stats.resource_refund + 0.01 * dummy("t1_druid_restoration_4p_chance") *
                0.01 * dummy("t1_druid_restoration_4p_pct") * stats.original_base_cost;
        end,
    });
    -- genesis bounty
    on_set_bonus(1835, 4, {
        stage = stages.modifiers,
        abilities = { spids.healing_touch, spids.nourish, spids.regrowth, spids.regrowth_2 },
        run = function(stats)
            add_extra_effect(stats, bit.bor(effect_flags.triggers_on_crit, effect_flags.should_track_crit_mod), 1.0,
                             sc.utils.spell_lname(sc.lookups.taq_druid_restoration_4p),
                             0.01*dummy("taq_druid_restoration_4p_pct"));
        end,
    });
    -- genesis cunning
    on_set_bonus(1838, 4, {
        stage = stages.modifiers,
        abilities = { spids.shred, spids.ferocious_bite, spids.mangle, spids.mangle_2, spids.mangle_3 },
        run = function(stats)
            add_extra_effect(stats,
                             bit.bor(effect_flags.is_periodic, effect_flags.triggers_on_crit,
                                     effect_flags.should_track_crit_mod),
                             1.0, sc.utils.spell_lname(sc.lookups.taq_druid_feral_4p),
                             0.01*dummy("taq_druid_feral_4p_pct"), 4, 1);
        end,
    });
    -- lifebloom gives half its cost back when it blooms, tbc's is another spell without it
    on_ability(408124, {
        stage = stages.modifiers,
        run = function(stats)
            stats.resource_refund_mul_hit = stats.resource_refund_mul_hit + 0.5 * stats.cost_actual;
        end,
    });
    -- nourish, more with one of the player's heals over time on the target
    if spids.nourish then
        local hots = {};
        for _, id in ipairs({ spids.rejuvenation, spids.rejuvenation_2, spids.regrowth, spids.regrowth_2, spids.lifebloom,
                              spids.wild_growth }) do
            table.insert(hots, tracked_buff(id, "friendly", true));
        end
        on_ability(spids.nourish, {
            stage = stages.modifiers,
            run = function(stats, spell, loadout, effects)
                for _, hot in ipairs(hots) do
                    if hot(effects) > 0 then
                        stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * 1.2;
                        return;
                    end
                end
            end,
        });
    end
    -- nature's grace, averaged: its buff on this spell's next casts by the chance a crit put it up, with a charge the next
    -- cast only, else every cast in its duration
    if sc.class_buffs[16886] then
        local buff = {};
        sc.loadouts.empty_effects(buff);
        sc.loadouts.apply_effect(buff, 16886, sc.class_buffs[16886], false, 1, false, true);
        local aura = sc.aura_info[16886];
        on_talent(16880, {
            matches = function(spell)
                return spell.direct ~= nil and bit.band(spell.flags, sc.spell_flags.channel) == 0;
            end,
            stage = stages.cast_time,
            run = function(stats, spell, loadout, effects)
                if config.settings.general_proc_buffs ~= config.proc_buffs.averaged then
                    return;
                end
                local p = stats.crit;
                if not aura.charges then
                    p = 1.0 - (1.0 - stats.crit)^math.max(1, math.ceil(aura.dur / math.max(stats.cast_time, stats.gcd)));
                end
                local buffed, buffed_gcd = sc.calc.cast_time_and_gcd(stats, spell.base_id, spell.direct, spell, loadout,
                                                                     effects, buff);
                stats.cast_time = (1.0 - p) * stats.cast_time + p * math.max(buffed, buffed_gcd);
                stats.gcd = (1.0 - p) * stats.gcd + p * buffed_gcd;
            end,
        });
    end
    -- primal fury, blood frenzy on forever, tbc's chance is not in its talent
    on_talent((sc.utils.client_matches(sc.client_flags.tbc) and 37116) or 16958, {
        matches = function(spell)
            return spell.power_type == sc.powers.rage and spell.direct ~= nil;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            if loadout.shapeshift == 1 then
                local chance = (sc.dummy_values.primal_fury_chance and 0.01 * dummy("primal_fury_chance", pts)) or
                    0.5 * pts;
                stats.resource_refund_mul_crit = stats.resource_refund_mul_crit + chance * 0.1 * dummy("primal_fury_rage");
            end
        end,
    });
elseif class == classes.shaman then
    -- elemental focus, averaged: by the chance a charge of clearcasting is left for this cast, tbc's procs on a crit
    local clearcast_spells, cost_cut, charges = clearcast_buff(16246);
    local on_crit = sc.utils.client_matches(sc.client_flags.tbc);
    on_talent(16164, {
        abilities = clearcast_spells,
        stage = stages.crit,
        run = function(stats)
            local p = 0.01 * dummy("elemental_focus_chance");
            if on_crit then
                p = p * stats.crit;
            end
            stats.clearcast_p = stats.clearcast_p + cost_cut * (1.0 - (1.0 - p)^charges);
        end,
    });
    -- lightning overload, a rune on vanilla
    if not sc.utils.client_matches(sc.client_flags.vanilla) then
        local overload = (sc.utils.client_matches(sc.client_flags.tbc) and 30675) or 408438;
        on_talent(overload, {
            abilities = { spids.lightning_bolt, spids.chain_lightning },
            stage = stages.modifiers,
            run = function(stats, spell, loadout, effects, pts)
                add_extra_effect(stats, 0, 0.01 * dummy("lightning_overload_chance", pts), sc.utils.spell_lname(overload), 0.5);
            end,
        });
    end
    -- the earthfury, set 2143 on forever; 25% chance of 35% of the base cost, from its description
    for _, set_id in ipairs({ 207, 2143 }) do
        on_set_bonus(set_id, 5, {
            abilities = { spids.healing_wave, spids.lesser_healing_wave },
            stage = stages.modifiers,
            run = function(stats)
                stats.resource_refund = stats.resource_refund + 0.25 * 0.35 * stats.original_base_cost;
            end,
        });
    end
    -- earthfury relief
    on_set_bonus(1713, 4, {
        abilities = { spids.healing_wave, spids.lesser_healing_wave, spids.riptide },
        stage = stages.modifiers,
        run = function(stats)
            stats.resource_refund = stats.resource_refund + 0.01 * dummy("t1_shaman_restoration_4p_chance") *
                0.01 * dummy("t1_shaman_restoration_4p_pct") * stats.original_base_cost;
        end,
    });
elseif class == classes.warlock then
    -- shadow vulnerability, its ranks are not linked in the data
    local shadow_vulnerability = {};
    for _, id in ipairs({ 17794, 17798, 17797, 17799, 17800 }) do
        local debuff = sc.hostile_buffs[id];
        if debuff then
            local own = bit.band(debuff[1][sc.aura_idx_flags], sc.aura_flags.requires_ownership) ~= 0;
            shadow_vulnerability[id] = tracked_buff(id, "hostile", own);
        end
    end
    -- improved shadow bolt
    on_talent(17793, {
        abilities = { spids.shadow_bolt },
        stage = stages.crit,
        run = function(stats, spell, loadout, effects, pts)
            if config.settings.general_proc_buffs ~= config.proc_buffs.averaged then
                return;
            end
            -- averages out the uptime based on crit for expectation, shown hit values use the full buff if present
            local isb_buff_val = nil;
            for rank_id, stacks in pairs(shadow_vulnerability) do
                if stacks(effects) > 0 then
                    -- talents can add to the debuff
                    isb_buff_val = math.max(isb_buff_val or 0, sc.hostile_buffs[rank_id][1][sc.aura_idx_value] +
                        (effects.aura_pts_flat[0][rank_id] or 0));
                end
            end
            local isb_uptime = 1.0 - (1.0 - stats.crit)^4;
            if isb_buff_val then
                stats.spell_mod = stats.spell_mod / (1.0 + isb_buff_val);
                stats.hit_inflation = stats.hit_inflation + (1.0 + isb_buff_val)/(1.0 + pts*0.04*isb_uptime) - 1;
            else
                stats.hit_inflation = stats.hit_inflation / (1.0 + pts*0.04*isb_uptime);
            end
            stats.spell_mod = stats.spell_mod * (1.0 + pts*0.04*isb_uptime);
        end,
    });
elseif class == classes.rogue then
    -- relentless strikes
    on_talent(14179, {
        matches = function(spell)
            return bit.band(spell.flags, bit.bor(sc.spell_flags.finishing_move_dmg, sc.spell_flags.finishing_move_dur)) ~= 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts)
            local chance = 0.01 * dummy("relentless_strikes_chance", pts);
            stats.resource_refund_mul_hit = stats.resource_refund_mul_hit +
                math.min(1.0, chance * stats.combo_pts) * dummy("relentless_strikes_energy");
        end,
    });
    -- mutilate, class_misc counts poisons on the target; vanilla's rune and tbc have the bonus only in the description
    local poisoned_pct = (sc.dummy_values.mutilate_poisoned_pct and dummy("mutilate_poisoned_pct")) or
        (sc.utils.client_matches(sc.client_flags.vanilla) and 20) or 50;
    on_ability(spids.mutilate, {
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects)
            if sc.utils.class_misc_count(effects, 0) > 0 then
                stats.target_vuln_mod_mul = stats.target_vuln_mod_mul * (1 + 0.01 * poisoned_pct);
            end
        end,
    });
elseif class == classes.warrior then
    -- deep wounds, a share of the weapon's average damage, with attack power and modifiers where the client counts them
    local sheet_damage = sc.mechanics.deep_wounds_sheet_damage;
    local dps_per_ap = sc.scaling.dps_per_ap;
    on_talent(12834, {
        matches = function(spell)
            local direct = spell.direct;
            return direct ~= nil and direct.school1 == schools.physical and
                bit.band(direct.flags, sc.comp_flags.no_attack) == 0 and
                bit.band(spell.flags, sc.spell_flags.requires_ranged_slot) == 0;
        end,
        stage = stages.modifiers,
        run = function(stats, spell, loadout, effects, pts, eval_flags)
            local hand = (bit.band(eval_flags, sc.calc.evaluation_flags.isolate_oh) ~= 0 and "oh") or "mh";
            local raw = effects.raw;
            local dmg = 0.5 * (raw["wpn_min_"..hand] + raw["wpn_max_"..hand]);
            if sheet_damage then
                dmg = (dmg + (loadout.ap + raw.ap_flat) * dps_per_ap * raw["wpn_delay_"..hand]) *
                    sc.calc.caster_phys_mod(effects, raw["wpn_subclass_"..hand]);
            end
            local share = (sc.dummy_values.deep_wounds_pct and 0.01 * dummy("deep_wounds_pct", pts)) or 0.2 * pts;
            add_extra_effect(stats,
                             bit.bor(effect_flags.is_periodic, effect_flags.triggers_on_crit, effect_flags.use_flat),
                             1.0,
                             sc.utils.spell_lname(12834),
                             share * dmg,
                             4,
                             3);
        end,
    });
end
