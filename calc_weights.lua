local _, sc = ...;

local L                                             = sc.L;

local spells                                        = sc.spells;
local spids                                         = sc.spids;
local schools                                       = sc.schools;
local spell_flags                                   = sc.spell_flags;

local client_matches                                = sc.utils.client_matches;
local client_flags                                  = sc.client_flags;

local bit_band                                      = bit.band;
local bit_bor                                       = bit.bor;
local bit_bnot                                      = bit.bnot;
local bit_lshift                                    = bit.lshift;

local config                                        = sc.config;

local manual_effects_zero_diff                      = sc.loadouts.manual_effects_zero_diff;
local effects_add_manual_diff                       = sc.loadouts.effects_add_manual_diff;
local effects_finalize_forced                       = sc.loadouts.effects_finalize_forced;
local empty_effects                                 = sc.loadouts.empty_effects;
local cpy_effects                                   = sc.loadouts.cpy_effects;
local effects_save_diff_written                     = sc.loadouts.effects_save_diff_written;
local effects_restore_diff_written                  = sc.loadouts.effects_restore_diff_written;
local loadout_read_id                               = sc.loadouts.loadout_read_id;

--------------------------------------------------------------------------------
local calc = sc.calc;

local fight_types                                   = calc.fight_types;
local evaluation_flags                              = calc.evaluation_flags;
local heal_or_absorb_flags                          = calc.heal_or_absorb_flags;
local finishing_move_flags                          = calc.finishing_move_flags;
local spell_stats_info                              = calc.spell_stats_info;
local spell_view                                    = calc.spell_view;
local cast_until_oom                                = calc.cast_until_oom;
local effective_hp_info                             = calc.effective_hp_info;
local calc_spell_eval                               = calc.calc_spell_eval;
local calc_effective_hp                             = calc.calc_effective_hp;

local dmg_magic_stat_weights = {
    { display = "SP", key = "sp", normalize_to = true},
    { display = "Int", key = "int"},
    { display = "Spirit", key = "spirit"},
    { display = "Crit", key = "crit_rating"},
    { display = "Hit", key = "hit_rating"},
    { display = client_matches(client_flags.forever) and "Pierce" or "Pen", key = "spell_pen"},
    { display = "MP5", key = "mp5"},
};

local heal_stat_weights = {
    { display = "HP", key = "sp", normalize_to = true},
    { display = "Int", key = "int"},
    { display = "Spirit", key = "spirit"},
    { display = "MP5", key = "mp5"},
    { display = "Crit", key = "crit_rating"},
};

local melee_stat_weights = {
    { display = "AP", key = "ap", normalize_to = true},
    { display = "Str", key = "str"},
    { display = "Agi", key= "agi"},
    { display = "Crit", key = "crit_rating"},
    { display = "Hit", key = "hit_rating"},
};
local ranged_stat_weights = {
    { display = "RAP", key = "rap", normalize_to = true},
    { display = "Agi", key= "agi"},
    { display = "Crit", key = "crit_rating"},
    { display = "Hit", key = "hit_rating"},
};

-- vanilla only
if client_matches(client_flags.vanilla) then
    for _, v in ipairs({melee_stat_weights, ranged_stat_weights}) do
        v[#v+1] = {display = "Skill", key = "weapon_skill"};
    end
end

-- tbc and beyond
if client_matches(bit_bnot(bit_bor(client_flags.vanilla, client_flags.forever))) then
    for _, v in ipairs({dmg_magic_stat_weights, heal_stat_weights, melee_stat_weights, ranged_stat_weights}) do
        v[#v+1] = {display = "Haste", key = "haste_rating"};
    end
    for _, v in ipairs({melee_stat_weights, ranged_stat_weights}) do
        if not client_matches(client_flags.forever) then
            v[#v+1] = {display = "Expr", key = "expertise_rating"};
        end
        v[#v+1] = {display = "Pen", key = "armor_pen"};
    end
end

local info_diff = {};
local spell_stats_diffed = {};
local diff = manual_effects_zero_diff();
local effects_diffed = {};
empty_effects(effects_diffed);
local effects_diffed_saved = {};

-- what a weighing evaluates and which info fields its deltas read; huge_zero: a huge result counts as no gain,
-- optional: no deltas at all when the field is missing or huge, with or without a change
local weighing = {
    spell = {
        metrics = {
            { field = "expected", delta = "effect_delta", weight = "effect_weight" },
            { field = "effect_per_sec", delta = "effect_per_sec_delta", weight = "effect_per_sec_weight", huge_zero = true },
            { field = "effect_until_oom", delta = "effect_until_oom_delta", weight = "effect_until_oom_weight", optional = true },
        },
        normalize_by = { "effect_per_sec_delta", "effect_delta" },
        evaluate = function(info, loadout, effects, spell, eval_flags, spell_id)
            spell_stats_info(info, spell_stats_diffed, spell, loadout, effects, eval_flags, spell_id);
            cast_until_oom(info, spell, spell_stats_diffed, loadout, effects, true, 0);
        end,
        last = {},
    },
    ehp = {
        list = {
            { display = "Stam", key = "stam", normalize_to = true },
            { display = "Armor", key = "armor" },
            { display = "Agi", key = "agi" },
            { display = "Def", key = "defense_skill_rating" },
            { display = "Dodge", key = "dodge_rating" },
            { display = "Parry", key = "parry_rating",
              available = function(loadout) return loadout.parry ~= 0; end },
            { display = "Block", key = "block_rating",
              available = function(_, effects) return effects.raw.can_block > 0; end },
        },
        metrics = {
            { field = "ehp", delta = "ehp_delta", weight = "ehp_weight", huge_zero = true },
        },
        normalize_by = { "ehp_delta" },
        evaluate = function(info, loadout, effects)
            effective_hp_info(info, loadout, effects, 0);
        end,
        last = {},
    },
};
if client_matches(bit_bnot(bit_bor(client_flags.vanilla, client_flags.forever))) then
    local list = weighing.ehp.list;
    list[#list + 1] = { display = "Resil", key = "resilience_rating" };
end

-- each weight's gain from one more of its stat, normalized to the list's normalize_to entry or, without a gain
-- there, to the smallest gain in the first of normalize_by that has one; entries not available get skip
local function weigh_stats(how, weights, normal_info, loadout, effects, spell, eval_flags, spell_id)

    local metrics = how.metrics;
    local normalize_table;
    local unweighable;

    cpy_effects(effects_diffed, effects);
    effects_save_diff_written(effects_diffed, effects_diffed_saved);

    for _, v in ipairs(weights) do
        if v.normalize_to then
            normalize_table = v;
        end
        v.skip = v.available and not v.available(loadout, effects) or nil;
        if v.skip then
            for _, m in ipairs(metrics) do
                v[m.delta] = 0;
            end
        else
            diff[v.key] = 1;

            effects_add_manual_diff(loadout, effects_diffed, diff);
            effects_finalize_forced(loadout, effects_diffed)

            how.evaluate(info_diff, loadout, effects_diffed, spell, eval_flags, spell_id);

            diff[v.key] = 0;
            effects_restore_diff_written(effects_diffed, effects_diffed_saved);

            for _, m in ipairs(metrics) do
                local before = normal_info[m.field];
                local after = info_diff[m.field];
                if m.optional and (not before or before == math.huge or after == math.huge) then
                    v[m.delta] = nil;
                    unweighable = unweighable or {};
                    unweighable[m] = true;
                elseif m.huge_zero and after == math.huge then
                    -- because (math.huge - math.huge) != 0
                    v[m.delta] = 0;
                else
                    v[m.delta] = after - before;
                end
            end
        end
    end

    if unweighable then
        for m in pairs(unweighable) do
            for _, v in ipairs(weights) do
                v[m.delta] = nil;
            end
        end
    end

    local eps = 0.000000001;
    local first = how.normalize_by[1];
    if normalize_table[first] < eps then
        local lowest = math.huge;
        for _, key in ipairs(how.normalize_by) do
            if lowest == math.huge and (key == first or normalize_table[key] < eps) then
                for _, v in ipairs(weights) do
                    if not v.skip and v[key] > eps and v[key] < lowest then
                        lowest = v[key];
                        normalize_table = v;
                    end
                end
            end
        end
        if lowest == math.huge or normalize_table[first] == 0 then
            normalize_table = nil;
        end
    end

    for _, m in ipairs(metrics) do
        local by = normalize_table and normalize_table[m.delta];
        for _, v in ipairs(weights) do
            if by and by ~= 0 and v[m.delta] then
                v[m.weight] = v[m.delta]/by;
            else
                v[m.weight] = 0;
            end
        end
    end

    return normalize_table;
end

-- action button tooltips are set again on every cooldown update, the calculator plan can change without a loadout read
local function stat_weights(normal_info, spell, loadout, effects, eval_flags, spell_id)

    local last = weighing.spell.last;
    local settings = config.settings;
    local read_id = loadout_read_id();
    if last.weights and
        last.read_id == read_id and
        last.spell == spell and
        last.spell_id == spell_id and
        last.loadout == loadout and
        last.effects == effects and
        last.eval_flags == eval_flags and
        last.calculator_mode == loadout.calculator_mode and
        last.proc_buffs == settings.general_proc_buffs and
        last.on_hit_procs == settings.general_on_hit_procs and
        last.behind_target == settings.loadout_behind_target and
        last.unbounded_aoe_targets == settings.loadout_unbounded_aoe_targets and
        not __sc_frame:IsShown() then

        return last.weights, last.normalize_table;
    end
    last.weights = nil;

    local weights;
    -- a source alias as the view it is evaluated through, a buff alias as the attack it changes, a damage share as
    -- its damage spell
    local weighed = spell_view(spell, loadout, effects);
    if bit_band(weighed.flags, spell_flags.alias) ~= 0 and spells[weighed.alias] then
        weighed = spells[weighed.alias];
    elseif weighed.damage_share_of then
        weighed = spells[weighed.damage_share_of];
    end
    local anycomp = weighed.direct or weighed.periodic;
    if bit_band(weighed.flags, heal_or_absorb_flags) ~= 0 then
        weights = heal_stat_weights;
    elseif bit_band(weighed.flags, spell_flags.requires_ranged_slot) ~= 0 then
    --elseif bit_band(anycomp.flags, comp_flags.applies_ranged) ~= 0 then
        weights = ranged_stat_weights;
    elseif anycomp.school1 ~= schools.physical then
        weights = dmg_magic_stat_weights;
    else
        weights = melee_stat_weights;
    end

    local normalize_table = weigh_stats(weighing.spell, weights, normal_info, loadout, effects, spell, eval_flags, spell_id);

    last.read_id = read_id;
    last.spell = spell;
    last.spell_id = spell_id;
    last.loadout = loadout;
    last.effects = effects;
    last.eval_flags = eval_flags;
    last.calculator_mode = loadout.calculator_mode;
    last.proc_buffs = settings.general_proc_buffs;
    last.on_hit_procs = settings.general_on_hit_procs;
    last.behind_target = settings.loadout_behind_target;
    last.unbounded_aoe_targets = settings.loadout_unbounded_aoe_targets;
    last.weights = weights;
    last.normalize_table = normalize_table;

    return weights, normalize_table;
end

-- effective health gained per stat, normal_info from calc_effective_hp with the finalized effects
local function ehp_stat_weights(normal_info, loadout, effects)

    local how = weighing.ehp;
    local last = how.last;
    local read_id = loadout_read_id();
    if last.weights and
        last.read_id == read_id and
        last.loadout == loadout and
        last.effects == effects and
        last.calculator_mode == loadout.calculator_mode and
        not __sc_frame:IsShown() then

        return last.weights, last.normalize_table;
    end
    last.weights = nil;

    local normalize_table = weigh_stats(how, how.list, normal_info, loadout, effects);

    last.read_id = read_id;
    last.loadout = loadout;
    last.effects = effects;
    last.calculator_mode = loadout.calculator_mode;
    last.weights = how.list;
    last.normalize_table = normalize_table;

    return how.list, normalize_table;
end

-- gain of a buff spell such as Slice and Dice, evaluated as the difference it makes to the aliased spell
local function spell_diff(out, fight_type, spell, spell_id, loadout, effects_finalized, effects_d, eval_flags)

    out.name = C_Spell.GetSpellName(spell_id);

    if bit_band(spell.flags, finishing_move_flags) ~= 0 then

        -- always use max combo pts for spell these diffs
        local combo_pts = 5;
        eval_flags = bit_bor(eval_flags, bit_lshift(combo_pts, evaluation_flags.num_combo_points_bit_start));
        if spell.rank == 0 then
            out.extra = string.format("|cFFA9A9A9 CP: %d|r", combo_pts);
        else
            out.extra = string.format("|cFFA9A9A9 R%d | CP: %d|r", spell.rank, combo_pts);
        end
    else
        if spell.rank == 0 then
            out.extra = "";
        else
            out.extra = string.format("|cFFA9A9A9 "..L["Rank"].." %d|r", spell.rank);
        end
    end

    out.disp = out.name..out.extra;
    out.id = spell_id;
    out.tex = C_Spell.GetSpellTexture(spell_id);

    out.heal_like = bit_band(spell.flags, heal_or_absorb_flags) ~= 0;
    out.tank_like = false;

    if fight_types.repeated_casts == fight_type then

        local info = calc_spell_eval(spell, loadout, effects_finalized, eval_flags, spell_id);
        local normal_exp = info.expected;
        local normal_eps = info.effect_per_sec;

        effects_finalize_forced(loadout, effects_d);
        info = calc_spell_eval(spell, loadout, effects_d, eval_flags, spell_id);

        if normal_exp == 0 then
            out.effect_changed_perc = nil;
        else
            out.effect_changed_perc = 100 * (info.expected / normal_exp - 1);
        end
        if normal_eps == 0 then
            out.effect_timed_changed_perc = nil;
        else
            out.effect_timed_changed_perc = 100 * (info.effect_per_sec / normal_eps - 1);
        end

        out.effect = info.expected - normal_exp;
        out.effect_timed = info.effect_per_sec - normal_eps;
        -- rounding from undone effects is no change, as in effects_differ
        if math.abs(out.effect) <= 0.000000001 * math.max(1, math.abs(normal_exp)) then
            out.effect = 0;
            out.effect_changed_perc = 0;
        end
        if math.abs(out.effect_timed) <= 0.000000001 * math.max(1, math.abs(normal_eps)) then
            out.effect_timed = 0;
            out.effect_timed_changed_perc = 0;
        end
    else
        eval_flags = bit_bor(eval_flags, evaluation_flags.at_max_mana);
        local info, stats = calc_spell_eval(spell, loadout, effects_finalized, eval_flags, spell_id);
        cast_until_oom(info, spell, stats, loadout, effects_finalized, true, eval_flags);

        local normal_exp_until_oom = info.effect_until_oom;
        local normal_time_until_oom = info.time_until_oom;

        effects_finalize_forced(loadout, effects_d);
        info = calc_spell_eval(spell, loadout, effects_d, eval_flags, spell_id);
        cast_until_oom(info, spell, stats, loadout, effects_d, true, eval_flags);

        -- nil: no longer runs out, -math.huge: runs out now
        if info.effect_until_oom == normal_exp_until_oom then
            out.effect = 0;
            out.effect_changed_perc = 0;
        elseif normal_exp_until_oom == math.huge then
            out.effect = -math.huge;
            out.effect_changed_perc = nil;
        elseif not info.effect_until_oom or normal_exp_until_oom == 0 or info.effect_until_oom == math.huge then
            out.effect = nil;
            out.effect_changed_perc = nil;
        else
            out.effect_changed_perc = 100 * (info.effect_until_oom / normal_exp_until_oom - 1);
            out.effect = info.effect_until_oom - normal_exp_until_oom;
        end

        if info.time_until_oom == normal_time_until_oom then
            out.effect_timed = 0;
            out.effect_timed_changed_perc = 0;
        elseif normal_time_until_oom == math.huge then
            out.effect_timed = -math.huge;
            out.effect_timed_changed_perc = nil;
        elseif not info.time_until_oom or normal_time_until_oom == 0 or info.time_until_oom == math.huge then
            out.effect_timed = nil;
            out.effect_timed_changed_perc = nil;
        else
            out.effect_timed_changed_perc = 100 * (info.time_until_oom / normal_time_until_oom - 1);
            out.effect_timed = info.time_until_oom - normal_time_until_oom;
        end
    end
end

local function ehp_diff(out, loadout, effects_finalized, effects_d, eval_flags)

    out.name = L["Effective Health"];

    out.extra = string.format(" "..L["EHP"]);

    out.disp = out.name;
    out.id = spids.dodge;
    out.tex = sc.ui.ehp_tex;

    out.heal_like = false;
    out.tank_like = true;

    eval_flags = bit_bor(eval_flags, evaluation_flags.at_max_hp);
    local info = calc_effective_hp(loadout, effects_finalized, eval_flags);

    local normal_ehp = info.ehp;

    effects_finalize_forced(loadout, effects_d);
    info = calc_effective_hp(loadout, effects_d, eval_flags);

    out.effect_timed = nil;
    out.effect_timed_changed_perc = nil;

    if normal_ehp == math.huge then
        out.effect_changed_perc = nil
        out.effect = nil;
    else
        out.effect_changed_perc = 100 * (info.ehp / normal_ehp - 1);
        out.effect = info.ehp - normal_ehp;
    end
end

calc.stat_weights                       = stat_weights;
calc.ehp_stat_weights                   = ehp_stat_weights;
calc.spell_diff                         = spell_diff;
calc.ehp_diff                           = ehp_diff;
