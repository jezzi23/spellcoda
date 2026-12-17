local _, sc                                     = ...;

local L                                         = sc.L;

local spell_flags                               = sc.spell_flags;
local spells                                    = sc.spells;
local spids                                     = sc.spids;
local schools                                   = sc.schools;
local comp_flags                                = sc.comp_flags;
local powers                                    = sc.powers;

local next_rank                                 = sc.utils.next_rank;
local best_rank_by_lvl                          = sc.utils.best_rank_by_lvl;
local highest_learned_rank                      = sc.utils.highest_learned_rank;
local effect_color                              = sc.utils.effect_color;
local spell_cost                                = sc.utils.spell_cost;
local spell_cast_time                           = sc.utils.spell_cast_time;
local format_number                             = sc.utils.format_number;
local color_by_lvl_diff                         = sc.utils.color_by_lvl_diff;
local write_item_info_from_link                 = sc.utils.write_item_info_from_link;
local secret_or                                 = sc.utils.secret_or;
local is_secret                                 = sc.utils.is_secret;

local update_loadout_and_effects                = sc.loadouts.update_loadout_and_effects;
local update_loadout_and_effects_diffed_from_ui = sc.loadouts.update_loadout_and_effects_diffed_from_ui;
local calculator_has_changes                    = sc.loadouts.calculator_has_changes;
local effects_finalize_forced                   = sc.loadouts.effects_finalize_forced;
local cpy_effects                               = sc.loadouts.cpy_effects;
local empty_effects                             = sc.loadouts.empty_effects;
local stats_diff_format                         = sc.loadouts.stats_diff_format;

local apply_items_cmp                           = sc.equipment.apply_items_cmp;
local slots                                     = sc.equipment.slots;
local wpn_skill_for_slot                        = sc.equipment.wpn_skill_for_slot;
local weapon_stats                              = sc.equipment.weapon_stats;
local ammo_dps                                  = sc.equipment.ammo_dps;
local inv_type_to_slot_ids                      = sc.equipment.inv_type_to_slot_ids;

local talent_pts                                = sc.talents.talent_pts;
local talent_idx                                = sc.talent_idx;

local fight_types                               = sc.calc.fight_types;
local stat_weights                              = sc.calc.stat_weights;
local ehp_stat_weights                          = sc.calc.ehp_stat_weights;
local cast_until_oom                            = sc.calc.cast_until_oom;
local spell_diff                                = sc.calc.spell_diff;
local ehp_diff                                  = sc.calc.ehp_diff;
local evaluation_flags                          = sc.calc.evaluation_flags;
local effect_flags                              = sc.calc.effect_flags;
local calc_spell_eval                           = sc.calc.calc_spell_eval;
local spell_view                                = sc.calc.spell_view;
local calc_spell_threat                         = sc.calc.calc_spell_threat;
local calc_spell_resource_regen                 = sc.calc.calc_spell_resource_regen;
local calc_effective_hp                         = sc.calc.calc_effective_hp;

local config                                    = sc.config;
-------------------------------------------------------------------------------
local tooltip_export                            = {};

local eps                                       = 0.000000001;

local tooltip_effects_diffed                    = {};
empty_effects(tooltip_effects_diffed);

-- Tooltip add, share signature so that optional right-hand side works
local function add_double_line(tooltip, lhs, rhs, rgb_r, rgb_g, rgb_b)
    if lhs == "" then
        lhs = " ";
    end
    if rhs == "" then
        rhs = " ";
    end
    tooltip:AddDoubleLine(lhs, rhs, rgb_r, rgb_g, rgb_b, rgb_r, rgb_g, rgb_b);
end
local function add_single_line(tooltip, lhs, rhs, rgb_r, rgb_g, rgb_b)
    local combined;
    if lhs == "" or rhs == "" then
        combined = lhs .. rhs;
    else
        combined = lhs .. " " .. rhs;
    end
    tooltip:AddLine(combined, rgb_r, rgb_g, rgb_b);
end

local add_line = add_double_line;

local pc_begin                                  = sc.power_curves.begin;
local pc_new_slot                               = sc.power_curves.new_slot;
local pc_fill                                   = sc.power_curves.fill;
local pc_value                                  = sc.power_curves.value;
local pc_escape                                 = sc.power_curves.escape;

-- GameTooltip lines whose numbers follow a secret current power, set again while the tooltip shows them
local live = {
    ctx = sc.power_curves.new_context(),
    -- evaluation at max power the line numbers come from
    info = nil,
    stats = nil,
    -- line records, reused
    lines = {},
    num = 0,
    -- curves by record index and number index, reused so a hovered spell keeps its points
    slots = {},
    tooltip_id = nil,
    last_line = 0,
    last_refresh = 0,
};

local drop_live_lines;

local function live_begin(tooltip, spell, spell_id, loadout, effects, eval_flags)
    live.ctx.active = false;
    if tooltip == GameTooltip then
        drop_live_lines(true);
        pc_begin(live.ctx, spell, spell_id, loadout, effects, eval_flags, true);
    end
end

local function show_live_line(rec)
    local s = rec.slots;
    if rec.n == 1 then
        rec.fs:SetFormattedText(rec.fmt, pc_value(s[1]));
    elseif rec.n == 2 then
        rec.fs:SetFormattedText(rec.fmt, pc_value(s[1]), pc_value(s[2]));
    elseif rec.n == 3 then
        rec.fs:SetFormattedText(rec.fmt, pc_value(s[1]), pc_value(s[2]), pc_value(s[3]));
    else
        rec.fs:SetFormattedText(rec.fmt, pc_value(s[1]), pc_value(s[2]), pc_value(s[3]), pc_value(s[4]));
    end
end

local function plain_piece(spec, v)
    if spec.fixed then
        return string.format(spec.fixed, v);
    end
    return format_number(v, spec.digits or 0);
end

-- right side from parts, strings stay as they are, specs are numbers (see power_curves.fill)
-- numbers that follow a secret power go through curves, the line is plain otherwise
local function add_live_line(tooltip, lhs, parts, r, g, b)
    local info, stats = live.info, live.stats;
    local ctx = live.ctx;
    local fmt = "";
    local n = 0;
    local slots;
    if ctx.active and tooltip == GameTooltip then
        local idx = live.num + 1;
        slots = live.slots[idx];
        if not slots then
            slots = {};
            live.slots[idx] = slots;
        end
        for _, part in ipairs(parts) do
            if type(part) == "string" then
                fmt = fmt .. pc_escape(part);
            else
                local v = part.value(info, stats);
                local piece;
                if n < 4 and (part.uses_until_oom and ctx.oom_frac or not part.uses_until_oom and ctx.x0) then
                    local slot = slots[n + 1];
                    if not slot then
                        slot = pc_new_slot();
                        slots[n + 1] = slot;
                    end
                    piece = pc_fill(ctx, slot, part, v, info, stats, part.digits or 0);
                end
                if piece then
                    n = n + 1;
                    fmt = fmt .. piece;
                else
                    fmt = fmt .. pc_escape(plain_piece(part, v));
                end
            end
        end
    end
    local text = "";
    for _, part in ipairs(parts) do
        if type(part) == "string" then
            text = text .. part;
        else
            text = text .. plain_piece(part, part.value(info, stats));
        end
    end
    add_line(tooltip, lhs, text, r, g, b);
    if n == 0 then
        return;
    end

    -- the tooltip's own line keeps the plain text at max power, invisible, to hold the space
    -- our font string on top of it shows the secret, a font string that held one stays secret
    local line = tooltip:NumLines();
    local target;
    if add_line == add_double_line then
        target = _G["GameTooltipTextRight" .. line];
    else
        target = _G["GameTooltipTextLeft" .. line];
        if lhs ~= "" then
            fmt = pc_escape(lhs) .. " " .. fmt;
        end
    end
    if not target then
        return;
    end
    live.num = live.num + 1;
    local rec = live.lines[live.num];
    if not rec then
        rec = { fs = tooltip:CreateFontString(nil, "OVERLAY") };
        live.lines[live.num] = rec;
    end
    rec.target, rec.placeholder, rec.r, rec.g, rec.b = target, target:GetText(), r, g, b;
    target:SetTextColor(r, g, b, 0);

    local fs = rec.fs;
    fs:SetFont(target:GetFont());
    fs:ClearAllPoints();
    if add_line == add_double_line then
        fs:SetPoint("RIGHT", target, "RIGHT", 0, 0);
    else
        fs:SetPoint("LEFT", target, "LEFT", 0, 0);
    end
    fs:SetTextColor(r, g, b, 1);
    fs:Show();
    rec.fmt, rec.n, rec.slots = fmt, n, slots;
    live.last_line = line;
    show_live_line(rec);
end

-- our font strings hidden, the tooltip lines visible again
-- when the tooltip was refilled without a clear, only lines still holding the placeholder are restored
drop_live_lines = function(refilled)
    for i = 1, live.num do
        local rec = live.lines[i];
        rec.fs:Hide();
        local text = refilled and rec.target:GetText();
        if not refilled or (not is_secret(text) and text == rec.placeholder) then
            rec.target:SetTextColor(rec.r, rec.g, rec.b, 1);
        end
    end
    live.num = 0;
end

local function live_written(tooltip_id)
    live.tooltip_id = tooltip_id;
    live.ctx.active = false;
end

-- numbers of the spell tooltip lines that can follow the power
local live_spec = {
    min_noncrit_floor = { value = function(info) return math.floor(info.min_noncrit_if_hit1); end, fixed = "%.0f" },
    max_noncrit_ceil = { value = function(info) return math.ceil(info.max_noncrit_if_hit1); end, fixed = "%.0f" },
    min_noncrit = { value = function(info) return info.min_noncrit_if_hit1; end, fixed = "%.1f" },
    min_crit_floor = { value = function(info) return math.floor(info.min_crit_if_hit1); end, fixed = "%.0f" },
    max_crit_ceil = { value = function(info) return math.ceil(info.max_crit_if_hit1); end, fixed = "%.0f" },
    min_crit = { value = function(info) return info.min_crit_if_hit1; end, fixed = "%.1f" },
    expected_st = { value = function(info) return info.expected_st; end, fixed = "%.1f" },
    expected = { value = function(info) return info.expected; end, fixed = "%.1f" },
    effect_per_sec = { value = function(info) return info.effect_per_sec; end, fixed = "%.1f" },
    threat = { value = function(info) return info.threat; end, fixed = "%.1f" },
    threat_per_sec = { value = function(info) return info.threat_per_sec; end, fixed = "%.1f" },
    power_per_swing = { value = function(info) return info.power_per_swing; end, fixed = "%.1f" },
    power_per_sec = { value = function(info) return info.power_per_sec; end, fixed = "%.1f" },
    cost = { value = function(_, stats) return stats.cost; end, fixed = "%.1f" },
    extra_power = { value = function(_, stats) return stats.extra_power; end, fixed = "%.0f" },
    effect_per_cost = {
        value = function(info) return info.effect_per_cost; end,
        num = function(info) return info.expected; end,
        den = function(_, stats) return stats.cost; end,
        fixed = "%.2f",
    },
    threat_per_cost = {
        value = function(info) return info.threat_per_cost; end,
        num = function(info) return info.threat; end,
        den = function(_, stats) return stats.cost; end,
        fixed = "%.2f",
    },
    effect_until_oom = { value = function(info) return info.effect_until_oom; end, digits = 1, uses_until_oom = true },
    casts_until_oom = { value = function(info) return info.num_casts_until_oom; end, fixed = "%.1f", uses_until_oom = true },
    time_until_oom = { value = function(info) return info.time_until_oom; end, fixed = "%.1f", uses_until_oom = true },
    mana = { value = function(info) return info.mana; end, fixed = "%.0f", uses_until_oom = true },
};

-- the list is shared and sorted in place: equal weights go by name, not by the previous spell's order
local function sort_stat_weights(weights, sort_by_field)
    for i = 1, #weights do
        local j = i;
        while j ~= 1 and (weights[j][sort_by_field] > weights[j - 1][sort_by_field] or
            (weights[j][sort_by_field] == weights[j - 1][sort_by_field] and
                weights[j].display < weights[j - 1].display)) do
            local tmp = weights[j];
            weights[j] = weights[j - 1];
            weights[j - 1] = tmp;
            j = j - 1;
        end
    end
end

-- built on first use: the localized strings are filled in at ADDON_LOADED
local school_lnames;
local function school_suffix(school)
    if not school then
        return "";
    end
    school_lnames = school_lnames or
        {L["Physical"], L["Holy"], L["Fire"], L["Nature"], L["Frost"], L["Shadow"], L["Arcane"]};
    return " (" .. school_lnames[school] .. ")";
end

-- effect line i of the direct ("direct_description", "direct_count") or periodic ("ot_...") lines
local function effect_line_desc(info, desc_key, count_key, i)
    local count = info[count_key .. i];
    if count ~= 1 then
        return string.format("%s %gx", info[desc_key .. i], count);
    end
    return info[desc_key .. i];
end

local function chance_suffix(chance, detail)
    if config.settings.tooltip_hide_chances then
        return detail and string.format(" (%s)", detail) or "";
    end
    if detail then
        return string.format(" (%.2f%%||%s)", 100 * chance, detail);
    end
    return string.format(" (%.2f%%)", 100 * chance);
end

local function effect_line_shown(flags, eval_flags)
    return bit.band(flags, effect_flags.optimistic) == 0 or
        bit.band(eval_flags, evaluation_flags.assume_single_effect) == 0;
end

local function format_bounce_spell(min_hit, max_hit, bounces, falloff)
    local bounce_str = "     + ";
    local mul = 1.0;
    for i = 1, bounces do
        mul = mul * falloff;
        if min_hit == max_hit then
            bounce_str = bounce_str .. string.format(" %.1f", mul * min_hit);
        else
            bounce_str = bounce_str .. string.format(" %.0f %s %.0f",
                math.floor(mul * min_hit),
                L["to"],
                math.ceil(mul * max_hit));
        end
        if i < bounces then
            bounce_str = bounce_str .. "  + ";
        end
    end
    return bounce_str;
end

-- returns the resistance and share, to compare ticks with
local add_mitigation_lines = (function()
    local res_details = sc.calc.res_details;
    local armor_details = sc.calc.armor_details;

    local function num(v)
        if v == math.floor(v) then
            return string.format("%d", v);
        end
        return string.format("%.1f", v);
    end
    local function term(v)
        if v < 0 then
            return " - " .. num(-v);
        end
        return " + " .. num(v);
    end

    -- ticks: the periodic component, left out when equal to the direct one (same_res, same_share)
    return function(tooltip, comp, spell, loadout, effects, stats, ticks, same_res, same_share)
        local label_suffix = ":";
        if ticks then
            label_suffix = " (" .. L["ticks"] .. "):";
        end
        local details = config.settings.tooltip_display_res_details;

        if comp.school1 == sc.schools.physical then
            local dr = (ticks and stats.target_dr_ot) or stats.target_dr;
            if dr == 0 then
                return nil;
            end
            local armor = armor_details((ticks and stats.attack_subclass_ot) or stats.attack_subclass, loadout, effects);
            if ticks and armor == same_res and dr == same_share then
                return armor, dr;
            end
            if details then
                local s = num(loadout.target_armor);
                if armor ~= loadout.target_armor then
                    s = s .. term(armor - loadout.target_armor) .. " = " .. num(armor);
                end
                s = s .. " -> ";
                add_line(tooltip,
                    L["Armor"] .. label_suffix,
                    string.format("%s%.1f%% %s", s, 100 * dr, L["mitigated"]),
                    effect_color("avoidance_info")
                );
            end
            return armor, dr;
        end

        local t = res_details(comp, spell, loadout, effects, (ticks and stats.extra_hit_ot) or stats.extra_hit);
        if not t then
            return nil;
        end
        if ticks and t.final == same_res and t.share == same_share then
            return t.final, t.share;
        end
        if details then
            -- base (with level resistance), modifiers, piercing: each as much as it changed the result
            local modded = math.max(0, t.scale * (t.res + t.debuff));
            local pierced;
            if t.pierce_after_floor then
                pierced = t.final;
            else
                pierced = math.max(0, t.scale * (t.res + t.debuff + t.pierce));
            end
            local base = t.res + t.lvl_res;
            local s = num(base);
            if modded ~= t.res then
                s = s .. term(modded - t.res);
            end
            if pierced ~= modded then
                s = s .. term(pierced - modded);
            end
            local sum = t.lvl_res + pierced;
            if sum ~= t.final then
                s = s .. " = " .. num(t.final) .. " " .. L["cap"];
            elseif sum ~= base then
                s = s .. " = " .. num(sum);
            end
            s = s .. " -> ";
            local share;
            if t.no_bonus then
                share = L["no bonus"];
            elseif t.binary and t.share > 0 then
                share = string.format("+%.1f%% %s", 100 * t.miss_added, L["binary miss"]);
            elseif t.share > 0 then
                share = string.format("%.1f%% %s", 100 * t.share, L["average resisted"]);
            else
                share = string.format("%.1f%% %s", -100 * t.share, L["average bonus"]);
                if t.share > -0.01 then
                    share = share .. " (" .. L["within deadzone"] .. ")";
                end
            end
            if t.tenth and t.share > 0 then
                share = share .. " (1/10)";
            end
            add_line(tooltip, L["Resistance"] .. label_suffix, s .. share, effect_color("avoidance_info"));
        end
        return t.final, t.share;
    end;
end)();

local add_partial_resist_line = (function()
    local res_details = sc.calc.res_details;
    local step_strs = {};

    return function(tooltip, comp, spell, loadout, effects, stats, ticks, same_res, same_share)
        if not config.settings.tooltip_display_partial_resists then
            return;
        end
        local t = res_details(comp, spell, loadout, effects, (ticks and stats.extra_hit_ot) or stats.extra_hit);
        if not t or t.num_steps == 0 or (ticks and t.final == same_res and t.share == same_share) then
            return;
        end
        local sum = 0;
        for i = 1, t.num_steps do
            sum = sum + t.chances[i];
            step_strs[i] = string.format("(%.1f%%||%sx)", 100 * t.chances[i],
                (string.format("%.2f", t.muls[i]):gsub("(%.%d)0$", "%1")));
        end
        for i = t.num_steps + 1, #step_strs do
            step_strs[i] = nil;
        end
        local label = L["Partial"];
        if t.share < 0 then
            label = L["Pierce"];
        end
        if ticks then
            label = label .. " (" .. L["ticks"] .. ", ";
        else
            label = label .. " (";
        end
        add_line(tooltip,
            string.format("%s%.1f%%):", label, 100 * sum),
            table.concat(step_strs, " "),
            effect_color("partial_hits")
        );
    end;
end)();

local function add_overview_lines(tooltip, comp, spell, loadout, stats, ticks, threat_only)
    if not config.settings.tooltip_display_avoidance_info then
        return;
    end
    local sfx = (ticks and "_ot") or "";
    local r, g, b = effect_color("avoidance_info");
    local melee = comp.school1 == sc.schools.physical and bit.band(comp.flags, comp_flags.no_attack) == 0;
    if threat_only and bit.band(comp.flags, comp_flags.always_hit) ~= 0 then
        melee = false;
    end
    local s = "|";
    if ticks then
        s = s .. " " .. L["Ticks"] .. " |";
    end
    if melee then
        s = s .. string.format(" %s %s |", L["Skill"], stats["attack_skill" .. sfx]);
    end
    s = s .. string.format(" %s +%.1f%%->%.1f%% %s |",
        L["Hit"], 100 * stats["extra_hit" .. sfx], 100 * stats["miss" .. sfx], L["Miss"]);
    if not threat_only then
        local mitigated;
        if comp.school1 == sc.schools.physical then
            mitigated = stats["target_dr" .. sfx];
        else
            mitigated = 1.0 - (1.0 - stats["target_avg_resi" .. sfx]) * (1.0 - stats["target_dr" .. sfx]);
        end
        s = s .. string.format(" %s %.1f%% |", L["Mitigated"], 100 * mitigated);
    end
    add_line(tooltip, "", s, r, g, b);

    if not melee then
        return;
    end
    s = "|";
    for _, v in ipairs({ { L["Dodge"], stats["dodge" .. sfx] }, { L["Parry"], stats["parry" .. sfx] },
            { L["Block"], stats["block" .. sfx] } }) do
        if v[2] > 0 then
            s = s .. string.format(" %s %.1f%% |", v[1], 100 * v[2]);
        end
    end
    if s ~= "|" then
        add_line(tooltip, "", s, r, g, b);
    end
end

local add_avoidance_lines = (function()
    local avoidance_details = sc.calc.avoidance_details;
    local parts = {};
    local num_parts = 0;

    local function part(v, what)
        if v ~= 0 then
            parts[num_parts + 1] = v;
            parts[num_parts + 2] = what;
            num_parts = num_parts + 2;
        end
    end
    -- parts that do not add up to the final chance were capped
    local function line(tooltip, label, ticks, base, base_what, final)
        local s = string.format("%.1f%% %s", 100 * base, base_what);
        local sum = base;
        for i = 1, num_parts, 2 do
            local v = parts[i];
            if v < 0 then
                s = s .. string.format(" - %.1f%% %s", -100 * v, parts[i + 1]);
            else
                s = s .. string.format(" + %.1f%% %s", 100 * v, parts[i + 1]);
            end
            sum = sum + v;
        end
        num_parts = 0;
        local chance = string.format("%.1f%%", 100 * final);
        if ticks then
            chance = L["ticks"] .. ", " .. chance;
        end
        if math.abs(sum - final) > 0.0005 then
            chance = chance .. " " .. L["cap"];
        end
        add_line(tooltip, string.format("%s (%s):", label, chance), s, effect_color("avoidance_info"));
    end

    return function(tooltip, comp, spell, loadout, effects, stats, ticks)
        if not config.settings.tooltip_display_avoidance_details then
            return;
        end
        local t = avoidance_details(comp, spell, loadout, effects, stats, ticks);
        local lvl_diff = loadout.target_lvl - loadout.lvl;
        local by_level = L["base"];
        if lvl_diff ~= 0 then
            by_level = string.format(L["(%+d levels)"], lvl_diff);
        end
        local skill_diff = string.format(L["(%d skill diff)"], t.gap);

        if t.miss > 0 then
            if t.melee then
                part(t.miss_skill, skill_diff);
                part(t.miss_dual_wield, L["dual wield"]);
                part(-t.hit, L["hit"]);
                line(tooltip, L["Miss"], ticks, t.miss_base, L["base"], t.miss);
            else
                part(t.miss_resisted, L["resisted"]);
                part(-t.hit, L["hit"]);
                line(tooltip, L["Miss"], ticks, t.miss_base, by_level, t.miss);
            end
        end
        if t.dodge > 0 then
            part(t.dodge_skill, skill_diff);
            part(-t.expertise, L["expertise"]);
            part(-t.dodge_effects, L["effects"]);
            line(tooltip, L["Dodge"], ticks, t.dodge_base, L["base"], t.dodge);
        end
        if t.parry > 0 then
            part(-t.expertise, L["expertise"]);
            part(-t.parry_effects, L["effects"]);
            line(tooltip, L["Parry"], ticks, t.parry_base, by_level, t.parry);
        end
    end;
end)();

local function add_glance_block_lines(tooltip, info, stats, eval_flags)
    local oh = "";
    if info.oh_info then
        oh = " | ...";
    end
    for i = 1, info.num_direct_effects do
        if i == info.glance_index and config.settings.tooltip_display_glance and
            effect_line_shown(info["direct_flags" .. i], eval_flags) then
            local avg_red = 0.5 * (stats.glance_min + stats.glance_max);
            add_line(
                tooltip,
                string.format("%s%s:",
                    effect_line_desc(info, "direct_description", "direct_count", i),
                    chance_suffix(info["hit_normal" .. i] * info["direct_utilization" .. i],
                        string.format("%.2fx to %.2fx", stats.glance_min, stats.glance_max))
                ),
                string.format("(%.0f to %.0f) to (%.0f to %.0f)%s",
                    math.floor(info["min_noncrit_if_hit" .. i] * stats.glance_min / avg_red),
                    math.ceil(info["max_noncrit_if_hit" .. i] * stats.glance_min / avg_red),
                    math.floor(info["min_noncrit_if_hit" .. i] * stats.glance_max / avg_red),
                    math.ceil(info["max_noncrit_if_hit" .. i] * stats.glance_max / avg_red),
                    oh
                ),
                effect_color("partial_hits")
            );
        elseif i == info.block_index and config.settings.tooltip_display_block and
            effect_line_shown(info["direct_flags" .. i], eval_flags) then
            local desc = string.format("%s%s:",
                effect_line_desc(info, "direct_description", "direct_count", i),
                chance_suffix(info["hit_normal" .. i] * info["direct_utilization" .. i]));
            if info["min_noncrit_if_hit" .. i] ~= info["max_noncrit_if_hit" .. i] then
                add_line(tooltip, desc,
                    string.format("%.0f to %.0f%s",
                        math.floor(info["min_noncrit_if_hit" .. i]),
                        math.ceil(info["max_noncrit_if_hit" .. i]),
                        oh),
                    effect_color("partial_hits")
                );
            else
                add_line(tooltip, desc,
                    string.format("%.1f%s", info["min_noncrit_if_hit" .. i], oh),
                    effect_color("partial_hits")
                );
            end
        end
    end
    if info.block_index == -1 and config.settings.tooltip_display_block and stats.block > 0 then
        add_line(tooltip,
            string.format("%s%s:", L["Block"], chance_suffix(stats.block)),
            string.format("%d %s", stats.block_amount, L["blocked"]),
            effect_color("partial_hits")
        );
    end
end

local starshards_ramps = sc.utils.client_matches(bit.bnot(sc.client_flags.tbc));

local function format_ramped_ticks(spell, total, base, ticks, tick_time, growth)
    if growth then
        local n = math.floor(ticks + 0.5);
        local tick = total * (growth - 1) / (growth^n - 1);
        local str = string.format("%.1f", tick);
        for _ = 2, n do
            tick = tick * growth;
            str = str..string.format(" -> %.1f", tick);
        end
        return string.format("%s %s %.1fs", str, L["every"], tick_time);
    end
    local sp_part = total - base;
    if spell.base_id == spids.curse_of_agony then
        local per_step = ticks / 3;
        return string.format("%.1f x %.0f -> %.1f x %.0f -> %.1f x %.0f %s %.1fs",
            (0.5 * base + sp_part) / ticks, per_step,
            total / ticks, per_step,
            (1.5 * base + sp_part) / ticks, per_step,
            L["every"],
            tick_time);
    end
    local first, last;
    if spell.base_id == spids.starshards and starshards_ramps then
        first, last = 2 / 3, 4 / 3;
    elseif spell.base_id == spids.wild_growth then
        local spread = 0.1425 * (ticks - 1) / 2;
        first, last = 1 + spread, 1 - spread;
    else
        return nil;
    end
    return string.format("%.1f -> %.1f %s %.1fs x %.0f",
        (first * base + sp_part) / ticks,
        (last * base + sp_part) / ticks,
        L["every"],
        tick_time,
        ticks);
end

local function stat_weights_tooltip(tooltip, weights_list, key, weight_normalize_to, effect_type_str)
    if weight_normalize_to[key .. "_delta"] and
        weight_normalize_to[key .. "_delta"] > 0 then
        local num_weights = 0;
        for _, v in ipairs(weights_list) do
            if not v.skip then
                num_weights = num_weights + 1;
            end
        end
        local max_weights_per_line = 4;

        add_line(
            tooltip,
            string.format("%s %s %s:",
                effect_type_str,
                L["per"],
                weight_normalize_to.display),
            string.format("%.3f, %s",
                weight_normalize_to[key .. "_delta"],
                L["weighing"]
                ),
            effect_color("stat_weights")
        );

        local stat_weights_str = "|";
        sort_stat_weights(weights_list, key .. "_weight");
        local i = 0;
        for _, v in ipairs(weights_list) do
            if not v.skip then
                i = i + 1;
                if math.abs(v[key .. "_weight"]) > eps then
                    stat_weights_str = stat_weights_str ..
                        string.format(" %.3f %s |", v[key .. "_weight"], v.display);
                else
                    stat_weights_str = stat_weights_str .. string.format(" %d %s |", 0, v.display);
                end
                if (i == max_weights_per_line and i ~= num_weights) or i == num_weights then
                    add_line(tooltip, "", stat_weights_str, effect_color("stat_weights"));
                    stat_weights_str = "|";
                end
            end
        end
    end
end

local function append_tooltip_spell_rank(tooltip, spell, lvl)
    if spell.rank == 0 then
        return;
    end

    local next_r = next_rank(spell);
    local best = best_rank_by_lvl(spell, lvl);

    local learn_lvl = spell.lvl_learn or spell.lvl_req;
    if learn_lvl > lvl then
        add_line(tooltip, L["Trained at level:"], string.format("%d", learn_lvl), effect_color("spell_rank"));
    elseif best and best.rank ~= spell.rank then
        add_line(tooltip, L["Downranked. Best available rank:"], string.format("%d", best.rank), effect_color("spell_rank"));
    elseif next_r then
        add_line(tooltip, "Next rank:", string.format("%d %s %d", next_r.rank, L["available at level"], next_r.lvl_req),
            effect_color("spell_rank"));
    end
end

local function append_tooltip_addon_name(tooltip)
    if config.settings.tooltip_display_addon_name then
        local loadout_extra_info = "";
        if config.settings.loadout_use_custom_lvl then
            loadout_extra_info = string.format(" (%s %d)", L["clvl"], config.settings.loadout_lvl);
        end
        add_line(tooltip,
            sc.core.addon_name .. " v" .. sc.core.version .. " | " .. config.active_profile_name .. loadout_extra_info,
            "", 1, 1, 1);
    end
end

local spell_jump_itr = pairs(spells);
local spell_jump_key = spell_jump_itr(spells);

-- SharedTooltipTemplate sets up the header and text fonts of its lines, no AddFontStrings:
-- that appends a line with the font string given, and the lines created after it copy its font
local function create_calc_tooltip(name)
    local tooltip = CreateFrame("GameTooltip", name, nil, "SharedTooltipTemplate");
    tooltip:SetOwner(UIParent, "ANCHOR_NONE");
end

create_calc_tooltip("sc_stat_calc_tooltip");
create_calc_tooltip("sc_calc_diff_tooltip");

local calc_diff_tooltip_scale = 0.85;

-- eval numbers of the before and after tooltips, copied out because calc reuses its result buffers
local calc_tooltip_snapshots = {
    [GameTooltip] = {},
    [sc_stat_calc_tooltip] = {},
};

local spell_id_of_cleared_tooltip = 0;
local clear_tooltip_refresh_id = 463;


local spell_tooltip_cached = {
    loadout = nil,
    effects = nil,
    effects_finalized = nil,
    diffed = nil,
    diffed_finalized = nil,
    needs_update = true,
}; -- filled on update need

local tooltip_spell_update_id = 0;

-- retail based clients give macro tooltips their own type, GetSpell is empty there and the first line holds the spell
local macro_tooltip_type = not GameTooltip:HasScript("OnTooltipSetSpell") and Enum.TooltipDataType.Macro;

-- the pet bar's Attack reports the player's Attack (6603)
local function pet_action_owner(owner)
    if not owner then
        return false;
    end
    if owner.PetActionButtonMixin_OnEnter or owner.GetPetActionID then
        return true;
    end
    local name = owner.GetName and owner:GetName();
    return name ~= nil and name:find("^PetActionButton%d") ~= nil;
end

local function tooltip_spell_id(tooltip)
    if pet_action_owner(tooltip:GetOwner()) then
        return nil;
    end
    local _, id = tooltip:GetSpell();
    if not id and macro_tooltip_type and tooltip:IsTooltipType(macro_tooltip_type) then
        local line = tooltip:GetPrimaryTooltipData().lines[1];
        if line and line.tooltipType == Enum.TooltipDataType.Spell then
            id = line.tooltipID;
        end
    end
    return secret_or(id, nil);
end

-- Meddles with tooltip and sets its spell id accordingly,
-- which in return is handled by "OnTooltipSetSpell" event
-- which finally calls write_spell_tooltip() to append to tooltip
-- live lines of the shown spell follow the power, dropped once the tooltip shows something else
local function refresh_live_lines()
    if live.num == 0 then
        return;
    end
    local t = GetTime();
    if t - live.last_refresh < 0.25 then
        return;
    end
    live.last_refresh = t;
    if not GameTooltip:IsShown() or tooltip_spell_id(GameTooltip) ~= live.tooltip_id or
        GameTooltip:NumLines() < live.last_line then
        drop_live_lines(true);
        return;
    end
    for i = 1, live.num do
        show_live_line(live.lines[i]);
    end
end

local function update_tooltip(tooltip, mod_change)
    if __spellcoda_test_all_spells__ and __sc_frame.spells_frame:IsShown() then
        spell_jump_key = spell_jump_itr(spells, spell_jump_key);
        if not spell_jump_key then
            spell_jump_key = spell_jump_itr(spells);
            print("Spells circled");
        end
        __sc_frame.spell_id_viewer_editbox:SetText(tostring(spell_jump_key));
    end
    if not (PlayerTalentFrame and PlayerTalentFrame:IsShown() and MouseIsOver(PlayerTalentFrame)) and
        tooltip:IsShown() then
        local id = tooltip_spell_id(tooltip);

        if id and (spells[id] or id == clear_tooltip_refresh_id or id == __sc_frame.spell_viewer_invalid_spell_id) then

            local update_id;

            -- Try to skip periodic update if nothing changed
            if (__sc_frame:IsShown() and __sc_frame.calculator_frame:IsShown()) or
                    config.settings.general_calc_global_compare then

                spell_tooltip_cached.loadout,
                spell_tooltip_cached.effects,
                spell_tooltip_cached.diffed,
                spell_tooltip_cached.effects_finalized,
                spell_tooltip_cached.diffed_finalized,
                update_id = update_loadout_and_effects_diffed_from_ui();
            else
                spell_tooltip_cached.loadout,
                spell_tooltip_cached.effects,
                spell_tooltip_cached.effects_finalized,
                update_id = update_loadout_and_effects();
            end

            local updated = update_id > tooltip_spell_update_id;
            tooltip_spell_update_id = update_id;

            if not updated then
                spell_tooltip_cached.needs_update = false;
                if not mod_change then
                    return;
                end
            end

            -- Workaround: need to set some spell id that exists to get tooltip refreshed when
            --            looking at custom spell id tooltip
            if id ~= clear_tooltip_refresh_id then
                spell_id_of_cleared_tooltip = id;
            end
            if id == __sc_frame.spell_viewer_invalid_spell_id then
                tooltip:SetSpellByID(__sc_frame.spell_viewer_invalid_spell_id);
            elseif config.settings.tooltip_clear_original then
                if (not config.settings.tooltip_shift_to_show or bit.band(sc.tooltip_mod, sc.tooltip_mod_flags.SHIFT) ~= 0) and
                    bit.band(spells[spell_id_of_cleared_tooltip].flags,
                        bit.bor(spell_flags.eval, spell_flags.resource_regen, spell_flags.no_threat, spell_flags.ehp)) ~= 0 then
                    tooltip:SetSpellByID(clear_tooltip_refresh_id);
                else
                    tooltip:SetSpellByID(spell_id_of_cleared_tooltip);
                end
            elseif id then
                tooltip:ClearLines();
                tooltip:SetSpellByID(id);
            end
        end
    end
end

tooltip_export.eval_mode = 0;
local eval_spid_before = 0;
local eval_dual_components = false;
local eval_combo_pts = false;
local eval_combo_pts_offset_from_eval_mode = 0;

local function eval_mode_scroll_fn(_, delta)
    --tooltip_export.eval_mode = math.max(0, tooltip_export.eval_mode + delta);
    tooltip_export.eval_mode = tooltip_export.eval_mode + delta;
end

-- key to dynamic flags, allowing scrolling through eval options depending on spell
local eval_mode_to_flag = {
    isolate_direct = -1,
    isolate_periodic = -1,
    isolate_mh = -1,
    isolate_oh = -1,
    expectation_of_self = -1,
};

local function append_to_txt_delimitered(str, append_str)
    if str ~= "" then
        str = str .. " | ";
    end
    return str .. append_str;
end

local function append_tooltip_spell_eval(tooltip, spell, spell_id, loadout, effects_base, effects_finalized, eval_flags)
    spell = spell_view(spell, loadout, effects_finalized);
    local anycomp = spell.direct or spell.periodic;

    local num_eval_mode_comps = 0;
    for k in pairs(eval_mode_to_flag) do
        eval_mode_to_flag[k] = -1;
    end
    if spell_id ~= eval_spid_before then
        tooltip_export.eval_mode = 0;
        eval_spid_before = spell_id;
        eval_dual_components = false;
        eval_combo_pts = false;
        eval_combo_pts_offset_from_eval_mode = loadout.resources[powers.combopoints] - 1;
    end

    -- Setup dynamice evalulation modes
    if eval_dual_components then
        eval_mode_to_flag.isolate_direct = num_eval_mode_comps;
        num_eval_mode_comps = num_eval_mode_comps + 1;
        eval_mode_to_flag.isolate_periodic = num_eval_mode_comps;
        num_eval_mode_comps = num_eval_mode_comps + 1;
    end

    local dual_wield_flags = bit.bor(comp_flags.applies_mh, comp_flags.applies_oh);
    local dual_wield = effects_finalized.raw.wpn_delay_oh > 0 and bit.band(anycomp.flags, dual_wield_flags) == dual_wield_flags;

    if dual_wield then
        eval_mode_to_flag.isolate_mh = num_eval_mode_comps;
        num_eval_mode_comps = num_eval_mode_comps + 1;
        eval_mode_to_flag.isolate_oh = num_eval_mode_comps;
        num_eval_mode_comps = num_eval_mode_comps + 1;
    end

    if bit.band(spell.flags, spell_flags.on_next_attack) ~= 0 then
        eval_mode_to_flag.expectation_of_self = num_eval_mode_comps;
        num_eval_mode_comps = num_eval_mode_comps + 1;
    end

    local eval_mode_combinations = bit.lshift(1, num_eval_mode_comps);
    if eval_mode_combinations == 4 then
        -- 4 combinations is always INVALID
        eval_mode_combinations = 3;
    end
    local eval_mode_mod = tooltip_export.eval_mode % eval_mode_combinations;

    if eval_combo_pts then
        eval_mode_combinations = 5;
        eval_mode_mod = tooltip_export.eval_mode % eval_mode_combinations;
        local combo_pts = 1 + (eval_combo_pts_offset_from_eval_mode + eval_mode_mod) % eval_mode_combinations;
        eval_flags = bit.bor(eval_flags, bit.lshift(combo_pts, evaluation_flags.num_combo_points_bit_start));
    end

    local evaluation_options = "";
    local scrollable_eval_mode_txt = "";

    -- Set eval flags depending on dynamic evaluation modes
    if dual_wield then
        if bit.band(eval_mode_mod, bit.lshift(1, eval_mode_to_flag.isolate_mh)) ~= 0 then
            eval_flags = bit.bor(eval_flags, evaluation_flags.isolate_mh);
        end
        if bit.band(eval_mode_mod, bit.lshift(1, eval_mode_to_flag.isolate_oh)) ~= 0 then
            eval_flags = bit.bor(eval_flags, evaluation_flags.isolate_oh);
        end
    end

    if eval_dual_components then
        if bit.band(eval_mode_mod, bit.lshift(1, eval_mode_to_flag.isolate_direct)) ~= 0 then
            eval_flags = bit.bor(eval_flags, evaluation_flags.isolate_direct);
        end
        if bit.band(eval_mode_mod, bit.lshift(1, eval_mode_to_flag.isolate_periodic)) ~= 0 then
            eval_flags = bit.bor(eval_flags, evaluation_flags.isolate_periodic);
        end
    end
    if bit.band(spell.flags, spell_flags.on_next_attack) ~= 0 then
        if bit.band(eval_mode_mod, bit.lshift(1, eval_mode_to_flag.expectation_of_self)) ~= 0 then
            eval_flags = bit.bor(eval_flags, evaluation_flags.expectation_of_self);
        end
    end

    local hybrid_spell = spell.healing_version;
    local ctrl = bit.band(sc.tooltip_mod, sc.tooltip_mod_flags.CTRL) ~= 0;
    if hybrid_spell and
        ((config.settings.general_prio_heal and not ctrl)
            or
            (not config.settings.general_prio_heal and ctrl)) then
        spell = spell.healing_version;
    end

    live_begin(tooltip, spell, spell_id, loadout, effects_finalized, eval_flags);
    local info, stats = calc_spell_eval(spell, loadout, effects_finalized, eval_flags, spell_id);
    cast_until_oom(info, spell, stats, loadout, effects_finalized, true, 0);
    live.info, live.stats = info, stats;

    local stats_eval, stat_normalize_to;
    if bit.band(eval_flags, evaluation_flags.stat_weights) ~= 0 then
        stats_eval, stat_normalize_to = stat_weights(info, spell, loadout, effects_base, eval_flags, spell_id);
    end

    if info.expected_direct ~= 0 and info.expected_ot ~= 0 then
        if not eval_dual_components then
            -- hack for first time view, can't know if dual components
            -- before spell is calculated and it's too late
            if eval_mode_combinations == 1 then
                eval_mode_combinations = 3;
            else
                eval_mode_combinations = eval_mode_combinations * 4;
            end
        end
        eval_dual_components = true;
    end

    if bit.band(spell.flags, bit.bor(spell_flags.finishing_move_dmg, spell_flags.finishing_move_dur)) ~= 0 and
        eval_mode_combinations == 1 then
        eval_mode_combinations = 5;
        eval_combo_pts = true;
    end

    local effect = "";
    local effect_per_sec = "";
    local effect_per_cost = "";
    local cost_per_sec = "";
    local cost_str = "";
    local cost_str_cap = "";
    if spell.power_type == sc.powers.mana then
        cost_str = L["mana"];
        cost_str_cap = L["Mana"];
    elseif spell.power_type == sc.powers.rage then
        cost_str = L["rage"];
        cost_str_cap = L["Rage"];
    elseif spell.power_type == sc.powers.energy then
        cost_str = L["energy"];
        cost_str_cap = L["Energy"];
    end

    local pwr;
    if anycomp and anycomp.school1 == schools.physical then
        if bit.band(anycomp.flags, comp_flags.applies_ranged) ~= 0 then
            pwr = L["RAP"];
        else
            pwr = L["AP"];
        end
    else
        pwr = L["SP"];
    end
    if bit.band(spell.flags, spell_flags.heal) ~= 0 then
        effect = L["Heal"];
        pwr = L["HP"];
        effect_per_sec = L["HPS"];
        effect_per_cost = L["Heal per "] .. cost_str;
        cost_per_sec = cost_str_cap .. " " .. L["per sec"];
    elseif bit.band(spell.flags, spell_flags.absorb) ~= 0 then
        effect = L["Absorb"];
        if not spell.damage_share_of then
            pwr = L["HP"];
        end
        effect_per_sec = L["HPS"];
        effect_per_cost = L["Absorb per"] .. " " .. cost_str;
        cost_per_sec = cost_str_cap .. " " .. L["per sec"];
    else
        effect = L["Damage"];
        effect_per_sec = L["DPS"];
        effect_per_cost = L["Damage per"] .. " " .. cost_str;
        cost_per_sec = cost_str_cap .. " " .. L["per sec"];
    end

    local snapshot = calc_tooltip_snapshots[tooltip];
    if snapshot then
        snapshot.valid = true;
        snapshot.kind = "eval";
        snapshot.effect_str = effect;
        snapshot.effect_per_sec_str = effect_per_sec;
        snapshot.effect_per_cost_str = effect_per_cost;
        snapshot.mana = spell.power_type == sc.powers.mana;
        snapshot.cd = bit.band(spell.flags, spell_flags.cd) ~= 0;
        snapshot.expected_st = info.expected_st;
        snapshot.expected = info.expected;
        snapshot.effect_per_sec = stats.cast_time ~= 0 and info.effect_per_sec or nil;
        snapshot.effect_per_cost = stats.cost ~= 0 and info.effect_per_cost or nil;
        snapshot.effect_until_oom = info.effect_until_oom;
        snapshot.time_until_oom = info.time_until_oom;
    end


    if dual_wield then
        local both = bit.bor(evaluation_flags.isolate_mh, evaluation_flags.isolate_oh);
        local both_band = bit.band(eval_flags, both);
        if both_band == 0 then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Combined main and offhand"]);
        elseif both_band == both then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["INVALID"]);
        elseif bit.band(eval_flags, evaluation_flags.isolate_mh) ~= 0 then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Main hand"]);
        elseif bit.band(eval_flags, evaluation_flags.isolate_oh) ~= 0 then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Offhand"]);
        end
    end

    if eval_dual_components then
        local both = bit.bor(evaluation_flags.isolate_direct, evaluation_flags.isolate_periodic);
        local both_band = bit.band(eval_flags, both);
        if both_band == 0 then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Combined direct & periodic"]);
        elseif both_band == both then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["INVALID"]);
        elseif bit.band(eval_flags, evaluation_flags.isolate_direct) ~= 0 then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Direct"]);
        elseif bit.band(eval_flags, evaluation_flags.isolate_periodic) ~= 0 then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Periodic"]);
        end
    end
    if spell.alias == sc.auto_attack_spell_id then
        scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt,
            string.format("%s %.0fs", L["Auto attack gained over"], stats.dur_ot));
    end
    if eval_combo_pts then
        scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt,
            string.format("%s: %d", L["Combo points"], stats.combo_pts));
    end
    if bit.band(spell.flags, spell_flags.on_next_attack) ~= 0 then
        if bit.band(eval_flags, evaluation_flags.expectation_of_self) ~= 0 then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Expectation of whole attack"]);
        else
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt,
                L["Expectation beyond auto attack"]);
        end
    end

    if info.expected_st ~= 0 and info.aoe_to_single_ratio > 1 then
        if info.expected ~= info.expected_st then
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Optimistic effect"]);
        else
            scrollable_eval_mode_txt = append_to_txt_delimitered(scrollable_eval_mode_txt, L["Single effect"]);
        end
    end

    if config.settings.tooltip_display_eval_options then
        if eval_mode_combinations > 1 then
            add_line(tooltip,
                string.format("%s %d/%d:",
                    L["Eval mode"],
                    eval_mode_mod + 1,
                    eval_mode_combinations),
                string.format("%s", scrollable_eval_mode_txt),

                1.0, 1.0, 1.0);

            evaluation_options = append_to_txt_delimitered(evaluation_options, L["Scroll wheel to change mode"]);
        else
            if scrollable_eval_mode_txt ~= "" then
                add_line(tooltip, L["Eval mode"]..":", scrollable_eval_mode_txt, 1.0, 1.0, 1.0);
            end
        end
        if hybrid_spell and not ctrl then
            if spell.healing_version then
                evaluation_options = append_to_txt_delimitered(evaluation_options, L["CTRL for healing"]);
            else
                evaluation_options = append_to_txt_delimitered(evaluation_options, L["CTRL for damage"]);
            end
        end

        -- while ALT is held the hint would name the mode releasing it shows, so it is left out; an empty line
        -- keeps the tooltip from shifting
        local alt_held = bit.band(sc.tooltip_mod, sc.tooltip_mod_flags.ALT) ~= 0;
        local alt_hint = info.expected_st ~= 0 and info.aoe_to_single_ratio > 1;
        if alt_hint and not alt_held then
            if info.expected ~= info.expected_st then
                evaluation_options = append_to_txt_delimitered(evaluation_options, L["ALT for 1.00x effect"]);
            else
                evaluation_options = append_to_txt_delimitered(evaluation_options,
                    string.format(L["ALT for %.2fx effect"], info.aoe_to_single_ratio));
            end
        end

        if evaluation_options ~= "" then
            add_line(tooltip, L["Use"]..":", evaluation_options, 1.0, 1.0, 1.0);
        elseif alt_hint then
            add_line(tooltip, " ", " ", 1.0, 1.0, 1.0);
        end
    end

    if config.settings.tooltip_display_target_info then
        local specified = "";
        if config.settings.loadout_unbounded_aoe_targets > 1 then
            specified = string.format("%dx |", config.settings.loadout_unbounded_aoe_targets);
        end
        if bit.band(spell.flags, bit.bor(spell_flags.absorb, spell_flags.heal)) ~= 0 then
            if loadout.friendly_hp_perc ~= 1 then
                add_line(tooltip,
                    L["Target"]..":",
                    string.format("%.0f%% %s", loadout.friendly_hp_perc * 100, L["Health"]),
                    effect_color("target_info"));
            end
        else
            local en_hp = "";
            if loadout.enemy_hp_perc ~= 1 then
                en_hp = string.format(" | %.0f%% %s", 100 * loadout.enemy_hp_perc, L["Health"]);
            end
            local extra_resil = "";
            if loadout.target_pvpres ~= 0 then
                extra_resil = string.format(" | %d %s", loadout.target_pvpres, L["Resil"]);
            end
            add_line(
                tooltip,
                L["Target"]..":",
                string.format("%s %s %s%d%s|r | %d %s | %d %s%s%s",
                    specified,
                    L["Level"],
                    color_by_lvl_diff(loadout.lvl, loadout.target_lvl),
                    loadout.target_lvl,
                    (loadout.target_lvl ~= loadout.lvl and
                        string.format(" (%+d)", loadout.target_lvl - loadout.lvl)) or "",
                    stats.target_armor,
                    L["Armor"],
                    (spell.direct and stats.target_resi) or stats.target_resi_ot,
                    L["Res"],
                    extra_resil,
                    en_hp
                ),
                effect_color("target_info")
            );
        end
    end

    local display_direct_avoidance = spell.direct and
        bit.band(spell.flags, bit.bor(spell_flags.heal, spell_flags.absorb, spell_flags.alias)) == 0 and
        bit.band(eval_flags, evaluation_flags.isolate_periodic) == 0;

    local direct_res, direct_share;
    if display_direct_avoidance then
        add_overview_lines(tooltip, spell.direct, spell, loadout, stats, false, false);
        add_avoidance_lines(tooltip, spell.direct, spell, loadout, effects_finalized, stats, false);
        direct_res, direct_share =
            add_mitigation_lines(tooltip, spell.direct, spell, loadout, effects_finalized, stats, false);
        add_glance_block_lines(tooltip, info, stats, eval_flags);
        add_partial_resist_line(tooltip, spell.direct, spell, loadout, effects_finalized, stats, false);
    end

    if config.settings.tooltip_display_normal and
        bit.band(eval_flags, evaluation_flags.isolate_periodic) == 0 and
        info.num_direct_effects > 0 and
        info.min_noncrit_if_hit1
    then
        if spell.direct then
            local hit_str;
            local hit = info.hit_normal1 * info.direct_utilization1;
            if hit ~= 1 then
                hit_str = chance_suffix(hit);
            else
                hit_str = "";
            end
            if info.min_noncrit_if_hit1 ~= info.max_noncrit_if_hit1 then
                -- dmg spells with real direct range
                local oh = "";
                if info.oh_info then
                    oh = string.format(" | %.0f %s %.0f",
                        math.floor(info.oh_info.min_noncrit_if_hit1),
                        L["to"],
                        math.ceil(info.oh_info.max_noncrit_if_hit1)
                    );
                end
                add_live_line(
                    tooltip,
                    string.format("%s%s:", effect, hit_str),
                    { live_spec.min_noncrit_floor, " " .. L["to"] .. " ", live_spec.max_noncrit_ceil, oh },
                    effect_color("normal")
                );
                if bit.band(eval_flags, evaluation_flags.assume_single_effect) == 0 and
                    stats.direct_jumps ~= 0 and stats.direct_jump_amp ~= 1 then
                    add_line(tooltip,
                        "",
                        format_bounce_spell(
                            info.min_noncrit_if_hit1,
                            info.max_noncrit_if_hit1,
                            stats.direct_jumps,
                            stats.direct_jump_amp
                        ),
                        effect_color("normal")
                    );
                end
            else
                local oh = "";
                if info.oh_info then
                    oh = string.format(" | %.1f", info.oh_info.min_noncrit_if_hit1);
                end
                add_live_line(
                    tooltip,
                    string.format("%s%s:", effect, hit_str),
                    { live_spec.min_noncrit, oh },
                    effect_color("normal")
                );
            end
        end

        for i = 1, info.num_direct_effects do
            if (i ~= 1 or not spell.direct) and i ~= info.glance_index and i ~= info.block_index and
                effect_line_shown(info["direct_flags" .. i], eval_flags) then
                local oh = "";
                if info.oh_info then
                    oh = " | ...";
                end
                if info["min_noncrit_if_hit" .. i] ~= info["max_noncrit_if_hit" .. i] then
                    add_line(
                        tooltip,
                        string.format("%s%s:",
                            effect_line_desc(info, "direct_description", "direct_count", i),
                            chance_suffix(info["hit_normal" .. i] * info["direct_utilization" .. i])),
                        string.format("%.0f to %.0f%s%s",
                            math.floor(info["min_noncrit_if_hit" .. i]),
                            math.ceil(info["max_noncrit_if_hit" .. i]),
                            school_suffix(info["direct_school" .. i]),
                            oh),
                        effect_color("normal")
                    );
                elseif info["min_noncrit_if_hit" .. i] ~= 0 then
                    add_line(
                        tooltip,
                        string.format("%s%s:",
                            effect_line_desc(info, "direct_description", "direct_count", i),
                            chance_suffix(info["hit_normal" .. i] * info["direct_utilization" .. i])),
                        string.format("%.1f%s%s",
                            info["min_noncrit_if_hit" .. i],
                            school_suffix(info["direct_school" .. i]),
                            oh),
                        effect_color("normal")
                    );
                end
                local jumps = info["direct_jumps" .. i];
                if jumps and jumps ~= 0 and info["direct_jump_amp" .. i] ~= 1 and
                    info["min_noncrit_if_hit" .. i] ~= 0 and
                    bit.band(eval_flags, evaluation_flags.assume_single_effect) == 0 then
                    add_line(tooltip,
                        "",
                        format_bounce_spell(
                            info["min_noncrit_if_hit" .. i],
                            info["max_noncrit_if_hit" .. i],
                            jumps,
                            info["direct_jump_amp" .. i]
                        ),
                        effect_color("normal")
                    );
                end
            end
        end
    end

    if config.settings.tooltip_display_crit and
        bit.band(eval_flags, evaluation_flags.isolate_periodic) == 0 and
        info.num_direct_effects > 0 then
        local crit_mod = stats.crit_mod;
        local special_crit_mod_str = "";

        if info.min_crit_if_hit1 ~= 0 and stats.num_special_crit_mod_tracked ~= 0 then
            local special_crit_mod = 0;
            for i = 1, stats.num_special_crit_mod_tracked do
                local effect_index = stats["special_crit_mod_tracked" .. i];
                if (bit.band(stats["extra_effect_flags" .. effect_index], effect_flags.base_on_periodic_effect) == 0 and
                        (bit.band(stats["extra_effect_flags" .. effect_index], effect_flags.is_periodic) == 0 or
                            bit.band(eval_flags, evaluation_flags.isolate_direct) == 0)) then
                    special_crit_mod_str = " + " .. stats["extra_effect_desc" .. effect_index];
                    special_crit_mod = special_crit_mod + stats["extra_effect_val" .. effect_index];
                end
            end
            crit_mod = stats.crit_mod * (1.0 + special_crit_mod);
        end

        local crit_chance_info_str = chance_suffix(info.crit1, string.format("%.2fx", crit_mod));
        if spell.direct and (info.crit1 ~= 0 or
                (spell.direct.school1 == schools.physical and
                    bit.band(spell.direct.flags, comp_flags.no_attack) == 0)) then
            local oh = "";
            if info.min_crit_if_hit1 ~= info.max_crit_if_hit1 then
                if info.oh_info then
                    oh = string.format(" | %.0f %s %.0f",
                        math.floor(info.oh_info.min_crit_if_hit1),
                        L["to"],
                        math.ceil(info.oh_info.max_crit_if_hit1)
                    );
                end
                add_live_line(
                    tooltip,
                    string.format("%s%s:", L["Critical"], crit_chance_info_str, oh),
                    { live_spec.min_crit_floor, " " .. L["to"] .. " ", live_spec.max_crit_ceil, special_crit_mod_str, oh },
                    effect_color("crit")
                );
            elseif info.min_crit_if_hit1 ~= 0 then
                if info.oh_info then
                    oh = string.format(" | %.1f", info.oh_info.min_crit_if_hit1);
                end
                add_live_line(
                    tooltip,
                    string.format("%s%s:", L["Critical"], crit_chance_info_str, oh),
                    { live_spec.min_crit, special_crit_mod_str, oh },
                    effect_color("crit")
                );
            end

            if bit.band(eval_flags, evaluation_flags.assume_single_effect) == 0 and
                stats.direct_jumps ~= 0 and stats.direct_jump_amp ~= 1 then
                add_line(
                    tooltip,
                    "",
                    format_bounce_spell(
                        info.min_crit_if_hit1,
                        info.max_crit_if_hit1,
                        stats.direct_jumps,
                        stats.direct_jump_amp),
                    effect_color("crit")
                );
            end
        end
        if spell.direct and stats.crit_excess > 0 then
            add_line(
                tooltip,
                L["Critical pushed off attack table:"],
                string.format("%.2f%%", 100 * stats.crit_excess),
                effect_color("crit")
            );
        end

        for i = 1, info.num_direct_effects do
            if (i ~= 1 or not spell.direct) and effect_line_shown(info["direct_flags" .. i], eval_flags) then
                if info["crit" .. i] ~= 0 then
                    if info["min_crit_if_hit" .. i] ~= info["max_crit_if_hit" .. i] then
                        add_line(
                            tooltip,
                            string.format("%s%s:",
                                effect_line_desc(info, "direct_description", "direct_count", i),
                                chance_suffix(info["crit" .. i] * info["direct_utilization" .. i])),
                            string.format("%.0f to %.0f%s",
                                math.floor(info["min_crit_if_hit" .. i]),
                                math.ceil(info["max_crit_if_hit" .. i]),
                                school_suffix(info["direct_school" .. i])),
                            effect_color("crit")
                        );
                    else
                        add_line(
                            tooltip,
                            string.format("%s%s:",
                                effect_line_desc(info, "direct_description", "direct_count", i),
                                chance_suffix(info["crit" .. i] * info["direct_utilization" .. i])),
                            string.format("%.1f%s",
                                info["min_crit_if_hit" .. i],
                                school_suffix(info["direct_school" .. i])),
                            effect_color("crit")
                        );
                    end
                end
            end
        end
    end

    if spell.periodic and
        bit.band(spell.flags, bit.bor(spell_flags.heal, spell_flags.absorb, spell_flags.alias)) == 0 and
        bit.band(eval_flags, evaluation_flags.isolate_direct) == 0 then
        local same_avoidance = display_direct_avoidance and
            stats.miss_ot == stats.miss and stats.dodge_ot == stats.dodge and stats.parry_ot == stats.parry;
        if not same_avoidance or stats.block_ot ~= stats.block or stats.extra_hit_ot ~= stats.extra_hit or
            stats.target_avg_resi_ot ~= stats.target_avg_resi or stats.target_dr_ot ~= stats.target_dr then
            add_overview_lines(tooltip, spell.periodic, spell, loadout, stats, true, false);
        end
        if not same_avoidance then
            add_avoidance_lines(tooltip, spell.periodic, spell, loadout, effects_finalized, stats, true);
        end
        add_mitigation_lines(tooltip, spell.periodic, spell, loadout, effects_finalized, stats, true,
            direct_res, direct_share);
        add_partial_resist_line(tooltip, spell.periodic, spell, loadout, effects_finalized, stats, true,
            direct_res, direct_share);
    end

    if config.settings.tooltip_display_normal and bit.band(eval_flags, evaluation_flags.isolate_direct) == 0 and info.num_periodic_effects > 0 then
        if spell.periodic then
            local hit_str;
            local hit = info.ot_hit_normal1 * info.ot_utilization1;
            if hit ~= 1 then
                hit_str = chance_suffix(hit);
            else
                hit_str = "";
            end
            local ramped = format_ramped_ticks(spell, info.ot_min_noncrit_if_hit1,
                info.ot_min_noncrit_if_hit_base1, info.ot_ticks1, info.ot_tick_time1, stats.tick_growth);
            if ramped then
                add_line(
                    tooltip,
                    string.format("%s%s:", effect, hit_str),
                    string.format("%.1f %s %.1fs (%s)",
                        info.ot_min_noncrit_if_hit1,
                        L["over"],
                        info.ot_dur1,
                        ramped),
                    effect_color("normal")
                );
            elseif info.ot_min_noncrit_if_hit1 ~= info.ot_max_noncrit_if_hit1 then
                add_line(
                    tooltip,
                    string.format("%s%s:", effect, hit_str),
                    string.format("%.0f %s %.0f %s %.1fs (%.0f %s %.0f %s %.1fs x %.0f)",
                        math.floor(info.ot_min_noncrit_if_hit1),
                        L["to"],
                        math.ceil(info.ot_max_noncrit_if_hit1),
                        L["over"],
                        info.ot_dur1,
                        math.floor(info.ot_min_noncrit_if_hit1 / info.ot_ticks1),
                        L["to"],
                        math.ceil(info.ot_max_noncrit_if_hit1 / info.ot_ticks1),
                        L["every"],
                        info.ot_tick_time1,
                        info.ot_ticks1),
                    effect_color("normal")
                );
            else
                add_line(
                    tooltip,
                    string.format("%s%s:", effect, hit_str),
                    string.format("%.1f %s %.1fs (%.1f %s %.1fs x %.0f)",
                        info.ot_min_noncrit_if_hit1,
                        L["over"],
                        info.ot_dur1,
                        info.ot_min_noncrit_if_hit1 / info.ot_ticks1,
                        L["every"],
                        info.ot_tick_time1,
                        info.ot_ticks1),
                    effect_color("normal")
                );
            end
        end
        for i = 1, info.num_periodic_effects do
            if (i ~= 1 or not spell.periodic) and effect_line_shown(info["ot_flags" .. i], eval_flags) then
                if info["ot_min_noncrit_if_hit" .. i] ~= 0.0 then
                    if info["ot_min_noncrit_if_hit" .. i] ~= info["ot_max_noncrit_if_hit" .. i] then
                        add_line(
                            tooltip,
                            string.format("%s%s:",
                                effect_line_desc(info, "ot_description", "ot_count", i),
                                chance_suffix(info["ot_hit_normal" .. i] * info["ot_utilization" .. i])),
                            string.format("%.0f %s %.0f %s %.1fs (%.0f %s %.0f %s %.1fs x %.0f)",
                                math.floor(info["ot_min_noncrit_if_hit" .. i]),
                                L["to"],
                                math.ceil(info["ot_max_noncrit_if_hit" .. i]),
                                L["over"],
                                info["ot_dur" .. i],
                                math.floor(info["ot_min_noncrit_if_hit" .. i] / info["ot_ticks" .. i]),
                                L["to"],
                                math.ceil(info["ot_max_noncrit_if_hit" .. i] / info["ot_ticks" .. i]),
                                L["every"],
                                info["ot_tick_time" .. i],
                                info["ot_ticks" .. i]),
                            effect_color("normal")
                        );
                    else
                        add_line(
                            tooltip,
                            string.format("%s%s:",
                                effect_line_desc(info, "ot_description", "ot_count", i),
                                chance_suffix(info["ot_hit_normal" .. i] * info["ot_utilization" .. i])),
                            string.format("%.1f %s %.1fs (%.1f %s %.1fs x %.0f)",
                                info["ot_min_noncrit_if_hit" .. i],
                                L["over"],
                                info["ot_dur" .. i],
                                info["ot_min_noncrit_if_hit" .. i] / info["ot_ticks" .. i],
                                L["every"],
                                info["ot_tick_time" .. i],
                                info["ot_ticks" .. i]),
                            effect_color("normal")
                        );
                    end
                end
            end
        end


        if info.num_periodic_effects > 0 and config.settings.tooltip_display_crit then
            if info.ot_crit1 ~= 0.0 and spell.periodic then
                local crit_mod_ot = stats.crit_mod_ot or stats.crit_mod;
                if stats.num_special_crit_mod_tracked ~= 0 then
                    local special_crit_mod = 0;
                    for i = 1, stats.num_special_crit_mod_tracked do
                        local effect_index = stats["special_crit_mod_tracked" .. i];

                        if (bit.band(stats["extra_effect_flags" .. effect_index], effect_flags.base_on_periodic_effect) ~= 0 and
                                bit.band(stats["extra_effect_flags" .. effect_index], effect_flags.is_periodic) ~= 0) then
                            special_crit_mod = special_crit_mod + stats["extra_effect_val" .. effect_index];
                        end
                    end

                    crit_mod_ot = crit_mod_ot * (1 + special_crit_mod);
                end
                local crit_chance_info_str = chance_suffix(info.ot_crit1, string.format("%.2fx", crit_mod_ot));

                local ramped;
                if info.ot_min_noncrit_if_hit1 ~= 0 then
                    ramped = format_ramped_ticks(spell, info.ot_min_crit_if_hit1,
                        info.ot_min_noncrit_if_hit_base1 * info.ot_min_crit_if_hit1 / info.ot_min_noncrit_if_hit1,
                        info.ot_ticks1, info.ot_tick_time1, stats.tick_growth);
                end
                if ramped then
                    add_line(
                        tooltip,
                        string.format("Critical%s:", crit_chance_info_str),
                        string.format("%.1f %s %.1fs (%s)",
                            info.ot_min_crit_if_hit1,
                            L["over"],
                            info.ot_dur1,
                            ramped),
                        effect_color("crit")
                    );
                elseif info.ot_min_crit_if_hit1 ~= info.ot_max_crit_if_hit1 then
                    add_line(
                        tooltip,
                        string.format("Critical%s:", crit_chance_info_str),
                        string.format("%.0f %s %.0f %s %.1fs (%.0f %s %.0f %s %.1fs x %.0f)",
                            math.floor(info.ot_min_crit_if_hit1),
                            L["to"],
                            math.ceil(info.ot_max_crit_if_hit1),
                            L["over"],
                            info.ot_dur1,
                            math.floor(info.ot_min_crit_if_hit1 / info.ot_ticks1),
                            L["to"],
                            math.ceil(info.ot_max_crit_if_hit1 / info.ot_ticks1),
                            L["every"],
                            info.ot_tick_time1,
                            info.ot_ticks1),
                        effect_color("crit")
                    );
                else
                    add_line(
                        tooltip,
                        string.format("Critical%s:", crit_chance_info_str),
                        string.format("%.1f %s %.1fs (%.1f %s %.1fs x %.0f)",
                            info.ot_min_crit_if_hit1,
                            L["over"],
                            info.ot_dur1,
                            info.ot_min_crit_if_hit1 / info.ot_ticks1,
                            L["every"],
                            info.ot_tick_time1,
                            info.ot_ticks1),
                        effect_color("crit")
                    );
                end
            end

            for i = 1, info.num_periodic_effects do
                if (i ~= 1 or not spell.periodic) and effect_line_shown(info["ot_flags" .. i], eval_flags) then
                    if info["ot_crit" .. i] ~= 0.0 then
                        if info["ot_min_crit_if_hit" .. i] ~= info["ot_max_crit_if_hit" .. i] then
                            add_line(
                                tooltip,
                                string.format("%s%s:",
                                    effect_line_desc(info, "ot_description", "ot_count", i),
                                    chance_suffix(info["ot_crit" .. i] * info["ot_utilization" .. i])),
                                string.format("%.0f %s %.0f %s %.1fs (%.0f %s %.0f %s %.1fs x %.0f)",
                                    math.floor(info["ot_min_crit_if_hit" .. i]),
                                    L["to"],
                                    math.ceil(info["ot_max_crit_if_hit" .. i]),
                                    L["over"],
                                    info["ot_dur" .. i],
                                    math.floor(info["ot_min_crit_if_hit" .. i] / info["ot_ticks" .. i]),
                                    L["to"],
                                    math.ceil(info["ot_max_crit_if_hit" .. i] / info["ot_ticks" .. i]),
                                    L["every"],
                                    info["ot_tick_time" .. i],
                                    info["ot_ticks" .. i]),
                                effect_color("crit")
                            );
                        else
                            add_line(
                                tooltip,
                                string.format("%s%s:",
                                    effect_line_desc(info, "ot_description", "ot_count", i),
                                    chance_suffix(info["ot_crit" .. i] * info["ot_utilization" .. i])),
                                string.format("%.1f %s %.1fs (%.1f %s %.1fs x %.0f)",
                                    info["ot_min_crit_if_hit" .. i],
                                    L["over"],
                                    info["ot_dur" .. i],
                                    info["ot_min_crit_if_hit" .. i] / info["ot_ticks" .. i],
                                    L["every"],
                                    info["ot_tick_time" .. i],
                                    info["ot_ticks" .. i]),
                                effect_color("crit")
                            );
                        end
                    end
                end
            end
        end
    end

    if config.settings.tooltip_display_expected then
        local extra_info_st = "";
        local extra_info_multi = "";

        if info.expected_direct > 0 and info.expected_ot > 0 then
            local direct_ratio = info.expected_direct / (info.expected_direct + info.expected_ot);
            extra_info_multi = extra_info_multi ..
                string.format("%.1f%% %s | %.1f%% %s",
                              direct_ratio * 100,
                              L["direct"],
                              (1.0 - direct_ratio) * 100,
                              L["periodic"]);

            local direct_ratio = info.expected_direct_st /
                (info.expected_direct_st + info.expected_ot_st);
            extra_info_st = extra_info_st ..
                string.format("%.1f%% %s | %.1f%% %s",
                              direct_ratio * 100,
                              L["direct"],
                              (1.0 - direct_ratio) * 100,
                              L["periodic"]);
        end
        if config.settings.general_proc_buffs == config.proc_buffs.averaged and spell.base_id == spids.shadow_bolt and talent_pts(effects_finalized, talent_idx.improved_shadow_bolt) ~= 0 then
            local isb_uptime = 1.0 - (1.0 - stats.crit)^4;

            extra_info_st = extra_info_st .. string.format("%s %.1f%%", L["ISB debuff uptime"], 100 * isb_uptime);
            extra_info_multi = extra_info_multi .. string.format("%s %.1f%%", L["ISB debuff uptime"], 100 * isb_uptime);
        end

        if info.expected_st ~= 0 and info.aoe_to_single_ratio > 1 then
            if extra_info_st == "" then
                extra_info_st = "1.00x "..L["effect"];
            else
                extra_info_st = "(" .. extra_info_st .. " | 1.00x "..L["effect"]..")";
            end
        end

        if extra_info_st ~= "" then
            extra_info_st = "(" .. extra_info_st .. ")";
        end
        add_live_line(
            tooltip,
            L["Expected"]..":",
            { live_spec.expected_st, " " .. extra_info_st },
            effect_color("expectation")
        );

        if info.expected ~= info.expected_st then
            local aoe_ratio = string.format("%.2fx effect", info.aoe_to_single_ratio);
            if extra_info_multi == "" then
                extra_info_multi = "(" .. aoe_ratio .. ")";
            else
                extra_info_multi = "(" .. extra_info_multi .. " | " .. aoe_ratio .. ")";
            end
            add_live_line(
                tooltip,
                L["Optimistic"]..":",
                { live_spec.expected, " " .. extra_info_multi },
                effect_color("expectation")
            );
        end
    end

    if config.settings.tooltip_display_effect_per_sec and stats.cast_time ~= 0 then
        local periodic_part = "";
        if (info.num_periodic_effects > 0 or bit.band(spell.flags, spell_flags.alias) ~= 0) and
            info.effect_per_dur ~= 0 and info.effect_per_dur ~= info.effect_per_sec then
            periodic_part = string.format("| %.1f %s %.0f sec", info.effect_per_dur,
                L["periodic for"], info.longest_ot_duration);
        end

        add_live_line(
            tooltip,
            string.format("%s:", effect_per_sec),
            { live_spec.effect_per_sec, " " .. L["by execution time"] .. " " .. periodic_part },
            effect_color("effect_per_sec")
        );
    end
    if config.settings.tooltip_display_threat and info.threat ~= 0 then
        add_live_line(
            tooltip,
            L["Expected threat"]..":",
            { live_spec.threat },
            effect_color("threat")
        );
    end
    if config.settings.tooltip_display_threat_per_sec and
        stats.cast_time ~= 0 and
        info.threat_per_sec ~= 0 then
        add_live_line(
            tooltip,
            L["Threat per sec"]..":",
            { live_spec.threat_per_sec },
            effect_color("threat")
        );
    end
    if config.settings.tooltip_display_avg_cast then
        local tooltip_cast = spell_cast_time(spell_id);
        if bit.band(spell.flags, bit.bor(spell_flags.uses_attack_speed, spell_flags.instant)) ~= 0 or
            (not tooltip_cast or math.abs(tooltip_cast - stats.cast_time_nogcd) > 0.00001) then
            local oh = "";
            if info.oh_stats then
                oh = string.format(" | %.3f", info.oh_stats.cast_time);
            end
            if stats.cast_time_nogcd ~= stats.cast_time then
                add_line(
                    tooltip,
                    L["Expected execution time"]..":",
                    string.format("%.1f sec (%.3f %s)", stats.gcd, stats.cast_time_nogcd, L["but GCD capped"]),
                    effect_color("execution_time")
                );
            else
                add_line(
                    tooltip,
                    L["Expected execution time"]..":",
                    string.format("%.3f%s sec", stats.cast_time, oh),
                    effect_color("execution_time")
                );
            end
        end
    end
    local tooltip_cost = spell_cost(spell_id);
    local energy_generated = info.power_per_swing and sc.class == sc.classes.rogue;
    local power_generated = info.power_per_swing and
        (energy_generated or sc.class == sc.classes.warrior or loadout.shapeshift == 1);
    if power_generated then
        if config.settings.tooltip_display_avg_cost then
            local oh = "";
            if info.oh_info then
                oh = string.format(" | %.1f", info.oh_info.power_per_swing);
            end
            add_live_line(
                tooltip,
                ((energy_generated and L["Expected energy generated"]) or L["Expected rage generated"])..":",
                { live_spec.power_per_swing, oh },
                effect_color("cost")
            );
        end
    elseif config.settings.tooltip_display_avg_cost and
        (not tooltip_cost or
            (spell.power_type == sc.powers.mana and math.abs(tooltip_cost - stats.cost) > 1.0) or
            (spell.power_type ~= sc.powers.mana and math.abs(tooltip_cost - stats.cost) > 0.1)) then
        local parts = { live_spec.cost };
        local open = " (";
        if stats.extra_power and spell.power_type ~= powers.combopoints and cost_str ~= "" then
            parts[#parts + 1] = open;
            parts[#parts + 1] = live_spec.extra_power;
            parts[#parts + 1] = " " .. L["extra"] .. " " .. cost_str;
            open = ", ";
        end
        if (stats.cost_refund or 0) > 0 and (stats.cost_before_refund or 0) > 0 then
            parts[#parts + 1] = open .. string.format("%.1f%% %s",
                100 * stats.cost_refund / stats.cost_before_refund, L["refunded"]);
            open = ", ";
        end
        if (stats.cost_lost_swing or 0) > 0 and (stats.cost_before_refund or 0) > 0 then
            parts[#parts + 1] = open .. string.format("%.1f%% %s",
                100 * stats.cost_lost_swing / stats.cost_before_refund, L["lost swing"]);
            open = ", ";
        end
        if open == ", " then
            parts[#parts + 1] = ")";
        end
        add_live_line(
            tooltip,
            L["Expected cost"]..":",
            parts,
            effect_color("cost")
        );
    end
    if config.settings.tooltip_display_effect_per_cost and stats.cost ~= 0 then
        add_live_line(
            tooltip,
            string.format("%s:", effect_per_cost),
            { live_spec.effect_per_cost },
            effect_color("effect_per_cost")
        );
    end
    if config.settings.tooltip_display_threat_per_cost and stats.cost ~= 0 and info.threat_per_cost ~= 0 then
        add_live_line(
            tooltip,
            string.format("%s %s:", L["Threat per"], cost_str),
            { live_spec.threat_per_cost },
            effect_color("effect_per_cost")
        );
    end
    if config.settings.tooltip_display_cost_per_sec and
        stats.cost ~= 0 and
        spell.power_type == sc.powers.mana then
        add_line(
            tooltip,
            string.format("%s:", cost_per_sec),
            string.format("- %.1f %s | + %.1f %s", info.cost_per_sec, L["out"], info.mp1, L["in"]),
            effect_color("cost_per_sec")
        );
    end
    if config.settings.tooltip_display_cost_per_sec and power_generated and stats.cast_time ~= 0 then
        add_live_line(
            tooltip,
            ((energy_generated and L["Energy"]) or L["Rage"]) .. " " .. L["per sec"] .. ":",
            { "+ ", live_spec.power_per_sec, " " .. L["in"] },
            effect_color("cost_per_sec")
        );
    end

    if config.settings.tooltip_display_cast_until_oom and
        spell.power_type == sc.powers.mana and
        (not config.settings.tooltip_hide_cd_coom or bit.band(spell.flags, spell_flags.cd) == 0)
    then
        add_live_line(
            tooltip,
            string.format("%s %s:", effect, L["until OOM"]),
            { live_spec.effect_until_oom, " (", live_spec.casts_until_oom, " " .. L["casts"] .. ", ",
              live_spec.time_until_oom, " " .. L["sec"] .. ")" },
            effect_color("normal")
        );
        if effects_finalized.raw.mana ~= 0 then
            add_live_line(
                tooltip,
                "",
                { "       " .. L["casting from"] .. " ", live_spec.mana, " " .. cost_str },
                effect_color("normal")
            );
        end
    end

    --if config.settings.tooltip_display_base_mod then
    -- use as debug tooltip, this info is not intuitive for viewing
    if __spellcoda_debug__ then
        if spell.direct and info.min_noncrit_if_hit_base1 and
            spell.direct.min ~= info.min_noncrit_if_hit_base1 then

            local armor_dr_adjusted = 1 / (1 - stats.target_dr);
            if info.min_noncrit_if_hit_base1 ~= info.max_noncrit_if_hit_base1 then
                add_line(
                    tooltip,
                    L["Direct base"]..":",
                    string.format("%.1f %s %.1f (+%.0f x %.3f mod) + %.0f = %.1f %s %.1f",
                        info.base_min,
                        L["to"],
                        info.base_max,
                        stats.base_mod_flat,
                        stats.base_mod,
                        stats.effect_mod_flat,
                        info.min_noncrit_if_hit_base1 * armor_dr_adjusted,
                        L["to"],
                        info.max_noncrit_if_hit_base1 * armor_dr_adjusted
                    ),
                    effect_color("sp_effect")
                );
            else
                add_line(
                    tooltip,
                    L["Direct base"]..":",
                    string.format("%.1f (+%.0f x %.3f mod) + %.0f = %.1f",
                        info.base_min,
                        stats.base_mod_flat,
                        stats.base_mod,
                        stats.effect_mod_flat,
                        info.min_noncrit_if_hit_base1 * armor_dr_adjusted
                    ),
                    effect_color("sp_effect")
                );
            end
        end
        if spell.periodic and info.ot_min_noncrit_if_hit_base1 and
            spell.periodic.min ~= info.ot_min_noncrit_if_hit_base1 then

            local armor_dr_adjusted = 1 / (1 - stats.target_dr_ot);
            if info.ot_min_noncrit_if_hit_base1 ~= info.ot_max_noncrit_if_hit_base1 then
                add_line(
                    tooltip,
                    L["Periodic base"]..":",
                    string.format("%.1f %s %.1f (+%.0f * %.3f mod) + %.0f = %.1f %s %.1f",
                        info.ot_base_min,
                        L["to"],
                        info.ot_base_max,
                        stats.base_mod_ot_flat,
                        stats.base_mod_ot,
                        stats.effect_mod_ot_flat,
                        info.ot_min_noncrit_if_hit_base1 * armor_dr_adjusted,
                        L["to"],
                        info.ot_max_noncrit_if_hit_base1 * armor_dr_adjusted
                    ),
                    effect_color("sp_effect")
                );
            else
                add_line(
                    tooltip,
                    L["Periodic base"]..":",
                    string.format("%.1f (+%.0f * %.3f mod) +%.0f = %.1f",
                        info.ot_base_min,
                        stats.base_mod_ot_flat,
                        stats.base_mod_ot,
                        stats.effect_mod_ot_flat,
                        info.ot_min_noncrit_if_hit_base1 * armor_dr_adjusted
                    ),
                    effect_color("sp_effect")
                );
            end
        end
    end

    if config.settings.tooltip_display_coef then
        local direct = spell.direct and stats.coef > 0 and bit.band(eval_flags, evaluation_flags.isolate_periodic) == 0;
        local periodic = spell.periodic and stats.coef_ot > 0 and bit.band(eval_flags, evaluation_flags.isolate_direct) == 0;
        local coef_str = "";
        if direct then
            coef_str = string.format("%.1f%%", 100 * stats.coef);
        end
        if direct and periodic then
            coef_str = coef_str .. " " .. L["direct"] .. " | ";
        end
        if periodic then
            coef_str = coef_str .. string.format("%.1f%%%s (%.1f%% x %.0f)",
                100 * stats.coef_ot * info.ot_ticks1,
                direct and " " .. L["periodic"] or "",
                100 * stats.coef_ot,
                info.ot_ticks1
            );
        end
        if direct or periodic then
            add_line(tooltip, string.format("%s (%s):", L["Coef"], pwr), coef_str, effect_color("sp_effect"));
        end
    end
    if config.settings.tooltip_display_sp_effect_calc then
        if spell.direct and stats.coef > 0 and bit.band(eval_flags, evaluation_flags.isolate_periodic) == 0 then
            local armor_dr_adjusted = 1 / (1 - stats.target_dr);
            add_line(
                tooltip,
                L["Direct"]..":   ",
                string.format("%.3f coef * %.3f mod * %.0f %s = %.1f",
                    stats.coef,
                    stats.spell_mod * armor_dr_adjusted,
                    stats.spell_power,
                    pwr,
                    stats.coef * stats.spell_mod * stats.spell_power * armor_dr_adjusted
                ),
                effect_color("sp_effect")
            );
        end
        if spell.periodic and stats.coef_ot > 0 and bit.band(eval_flags, evaluation_flags.isolate_direct) == 0 then
            local armor_dr_adjusted = 1 / (1 - stats.target_dr_ot);
            add_line(
                tooltip,
                L["Periodic"]..":",
                string.format("%.0f %s * %.3f %s * %.3f mod * %.0f %s",
                    info.ot_ticks1,
                    L["ticks"],
                    stats.coef_ot,
                    L["coef"],
                    stats.spell_mod_ot * armor_dr_adjusted,
                    stats.spell_power_ot,
                    pwr
                ),
                effect_color("sp_effect")
            );
            add_line(
                tooltip,
                "           ",
                string.format("= %.0f %s * %.1f = %.1f",
                    info.ot_ticks1,
                    L["ticks"],
                    stats.coef_ot * stats.spell_mod_ot * stats.spell_power_ot * armor_dr_adjusted,
                    stats.coef_ot * stats.spell_mod_ot * stats.spell_power_ot * info.ot_ticks1 * armor_dr_adjusted),
                effect_color("sp_effect")
            );
        end
    end
    if config.settings.tooltip_display_sp_effect_ratio and
        ((spell.direct and stats.coef > 0) or (spell.periodic and stats.coef_ot > 0)) then
        local effect_base = 0;
        local effect_total = 0;
        local sp = 0;
        if spell.direct then
            effect_base = effect_base + 0.5 * (info.min_noncrit_if_hit_base1 + info.max_noncrit_if_hit_base1);
            effect_total = effect_total + 0.5 * (info.min_noncrit_if_hit1 + info.max_noncrit_if_hit1);
            sp = stats.spell_power;
        end
        if spell.periodic then
            effect_base = effect_base + 0.5 * (info.ot_min_noncrit_if_hit_base1 + info.ot_max_noncrit_if_hit_base1);
            effect_total = effect_total + 0.5 * (info.ot_min_noncrit_if_hit1 + info.ot_max_noncrit_if_hit1);
            sp = math.max(sp, stats.spell_power_ot);
        end
        local effect_sp = effect_total - effect_base;

        if effect_base ~= 0 then
            add_line(
                tooltip,
                string.format("%s %.0f %s:", L["Improved by"], sp, pwr),
                string.format("%.1f%% (%.1f%% %s, %.1f%% %s)",
                    100 * effect_sp / effect_base,
                    100 * effect_base / (effect_base + effect_sp),
                    L["base"],
                    100 * effect_sp / (effect_base + effect_sp),
                    pwr
                ),
                effect_color("sp_effect")
            );
        end
    end
    if config.settings.tooltip_display_spell_rank then
        append_tooltip_spell_rank(tooltip, spell, loadout.lvl);
    end
    if config.settings.tooltip_display_spell_id then
        add_line(
            tooltip,
            L["Spell ID"]..":",
            string.format("%d", spell_id),
            effect_color("spell_rank")
        );
    end

    if bit.band(eval_flags, evaluation_flags.stat_weights) ~= 0 and
        stat_normalize_to and
        -- stat weights with spells like heroic strike when evaluating beyond normal attack is unhelpful and confusing so don't show that
        (bit.band(spell.flags, spell_flags.on_next_attack) == 0 or bit.band(eval_flags, evaluation_flags.expectation_of_self) ~= 0) then
        if config.settings.tooltip_display_stat_weights_effect then
            stat_weights_tooltip(tooltip, stats_eval, "effect", stat_normalize_to, effect);
        end
        if config.settings.tooltip_display_stat_weights_effect_per_sec then
            stat_weights_tooltip(tooltip, stats_eval, "effect_per_sec", stat_normalize_to, effect_per_sec);
        end

        if config.settings.tooltip_display_stat_weights_effect_until_oom and
            spell.power_type == sc.powers.mana and
            info.cost_per_sec > 0 and
            (not config.settings.tooltip_hide_cd_coom or bit.band(spell.flags, spell_flags.cd) == 0) then
            stat_weights_tooltip(tooltip, stats_eval, "effect_until_oom", stat_normalize_to, effect .. " "..L["until OOM"]..":");
        end
    end
end

local function append_tooltip_header(tooltip)
    if tooltip == GameTooltip then
        append_tooltip_addon_name(tooltip);
        if config.settings.general_calc_global_compare or
            (__sc_frame.calculator_frame:IsShown() and __sc_frame:IsShown()) then

            if calculator_has_changes() then
                tooltip:AddLine(L["CALCULATOR MODE: AFTER CHANGES"], 1.0, 0.0, 0.0);
            else
                tooltip:AddLine(L["CALCULATOR MODE"], 1.0, 0.0, 0.0);
            end
        end
    else
        tooltip:AddLine(L["CALCULATOR MODE: BEFORE CHANGES"], 1.0, 0.0, 0.0);
    end
end
local function append_tooltip_resource_regen(tooltip, info, spell)

    if spell.direct then
        add_line(
            tooltip,
            L["Mana"]..":",
            string.format("%.1f", info.restored),
            effect_color("normal")
        );
    end
    if spell.periodic then
        local chance_str = "";
        if info.tick_chance ~= 1.0 then
            chance_str = chance_suffix(info.tick_chance);
        end
        add_line(
            tooltip,
            L["Mana"]..chance_str..":",
            string.format("%.1f %s %.1fs (%.1f %s %.1fs x %.0f)",
                info.tick_restored * info.ticks,
                L["over"],
                info.dur,
                info.tick_restored,
                L["every"],
                info.tick_time,
                info.ticks
            ),
            effect_color("normal")
        );
    end
    if info.cost > 0 then
        add_line(
            tooltip,
            L["Cost"]..":",
            string.format("%.0f", info.cost),
            effect_color("cost")
        );
    end
    add_line(
        tooltip,
        L["Expected"]..":",
        string.format("%.1f", info.total_restored),
        effect_color("expectation")
    );
end

local function append_tooltip_only_threat(tooltip, info, stats, spell, spell_id, loadout, effects)

    if spell.direct then
        add_overview_lines(tooltip, spell.direct, spell, loadout, stats, false, true);
        add_avoidance_lines(tooltip, spell.direct, spell, loadout, effects, stats, false);
    end

    if config.settings.tooltip_display_threat then
        add_line(
            tooltip,
            L["Expected threat"]..":",
            string.format("%.1f", info.threat),
            effect_color("threat")
        );
    end
    if config.settings.tooltip_display_threat_per_sec and
        stats.cast_time ~= 0 then
        add_line(
            tooltip,
            L["Threat per sec"]..":",
            string.format("%.1f", info.threat_per_sec),
            effect_color("threat")
        );
    end
    if config.settings.tooltip_display_avg_cast then
        local tooltip_cast = spell_cast_time(spell_id);
        if bit.band(spell.flags, bit.bor(spell_flags.uses_attack_speed, spell_flags.instant)) ~= 0 or
            (not tooltip_cast or math.abs(tooltip_cast - stats.cast_time_nogcd) > 0.00001) then
            if stats.cast_time_nogcd ~= stats.cast_time then
                add_line(
                    tooltip,
                    L["Expected execution time"]..":",
                    string.format("%.1f %s (%.3f %s)", stats.gcd, L["sec"], stats.cast_time_nogcd, L["but GCD capped"]),
                    effect_color("execution_time")
                );
            else
                add_line(
                    tooltip,
                    L["Expected execution time"]..":",
                    string.format("%.3f %s", stats.cast_time, L["sec"]),
                    effect_color("execution_time")
                );
            end
        end
    end

    if config.settings.tooltip_display_threat_per_cost and stats.cost ~= 0 and info.threat_per_cost ~= 0 then
        local cost_str = "";
        if spell.power_type == sc.powers.mana then
            cost_str = L["mana"];
        elseif spell.power_type == sc.powers.rage then
            cost_str = L["rage"];
        elseif spell.power_type == sc.powers.energy then
            cost_str = L["energy"];
        end
        add_line(
            tooltip,
            string.format("%s %s:", L["Threat per"], cost_str),
            string.format("%.2f", info.threat_per_cost),
            effect_color("effect_per_cost")
        );
    end
end

local function format_percentage(perc)
    return string.format("%.3f", 100*perc):gsub("%.?0+$", "").."%";
end

local function append_tooltip_ehp(tooltip, info, loadout, effects)

    add_line(
        tooltip,
        string.format("%s:", L["Player"]),
        string.format(" Defense skill %d | %d %s", info.player_defense, info.player_armor, L["Armor"])..
            (sc.utils.client_matches(bit.bnot(bit.bor(sc.client_flags.vanilla, sc.client_flags.forever))) and
             string.format(" | %d %s", info.player_resil, L["Resilience"]) or ""),
        effect_color("target_info")
    );
    add_line(
        tooltip,
        string.format("%s:", L["Target PvE"]),
        string.format(" Level %s%d|r | %s %d",
            color_by_lvl_diff(loadout.lvl, loadout.target_lvl),
            loadout.target_lvl,
            L["Attack skill"],
            loadout.target_lvl*5
        ),
        effect_color("target_info")
    );

    add_line(
        tooltip,
        string.format("%s:", L["Damage reduction (armor)"]),
        string.format("%s", format_percentage(info.player_armor_dr)),
        effect_color("normal")
    );
    add_line(
        tooltip,
        string.format("%s:", L["Physical damage taken (other)"]),
        format_percentage(info.player_vuln_phys - 1.0),
        effect_color("normal")
    );

    add_line(
        tooltip,
        string.format("%s (0x):", L["Miss"]),
        format_percentage(info.player_miss),
        effect_color("normal")
    );
    add_line(
        tooltip,
        string.format("%s (0x):", L["Dodge"]),
        format_percentage(info.player_dodge),
        effect_color("normal")
    );
    add_line(
        tooltip,
        string.format("%s (0x):", L["Parry"]),
        format_percentage(info.player_parry),
        effect_color("normal")
    );
    add_line(
        tooltip,
        string.format("%s (1x):", L["Block"]),
        format_percentage(info.player_block)..(info.player_block > 0 and " *" or ""),
        effect_color("normal")
    );
    local extra;
    if info.player_crush_excess > 0 then
        extra = string.format(" (%s %s)", format_percentage(info.player_crush_excess), L["pushed off attack table"]);
    else
        extra = "";
    end
    add_line(
        tooltip,
        string.format("%s (1.5x):", L["Crushing blow"]),
        string.format("%s%s", format_percentage(info.player_crush), extra),
        effect_color("crit")
    );
    if info.player_crit_excess > 0 then
        extra = string.format(" (%s %s)", format_percentage(info.player_crit_excess), L["pushed off attack table"]);
    else
        extra = "";
    end
    add_line(
        tooltip,
        string.format("%s (%sx):", L["Critical hit"], string.format("%.3f", info.player_crit_mod):gsub("%.?0+$", "")),
        string.format("%s%s", format_percentage(info.player_crit), extra),
        effect_color("crit")
    );
    add_line(
        tooltip,
        string.format("%s (1x):", L["Normal hit"]),
        format_percentage(info.player_hit),
        effect_color("normal")
    );
    if info.player_block > 0 then
        tooltip:AddLine("* "..L["Block value ignored. Attacker's damage and speed are not assumed"],
            0.5, 0.5, 0.5, true);
    end


    tooltip:AddLine(" ");
    add_line(
        tooltip,
        string.format("%s:", L["Damage reduction (total)"]),
        format_percentage(info.player_dr_total),
        effect_color("normal")
    );
    add_line(
        tooltip,
        string.format("%s:", L["Health"]),
        string.format("%d", info.player_hp),
        effect_color("normal")
    );
    if info.ehp < math.huge then
        add_line(
            tooltip,
            string.format("%s:", L["Effective health"]),
            string.format("%d", info.ehp),
            effect_color("expectation")
        );
    end

    local snapshot = calc_tooltip_snapshots[tooltip];
    if snapshot then
        snapshot.valid = true;
        snapshot.kind = "ehp";
        snapshot.ehp = info.ehp;
        snapshot.player_hp = info.player_hp;
        snapshot.player_dr_total = info.player_dr_total;
    end

    if info.ehp < math.huge then
        local weights, normalize_to = ehp_stat_weights(info, loadout, effects);
        if normalize_to then
            stat_weights_tooltip(tooltip, weights, "ehp", normalize_to, L["Effective health"]);
        end
    end
end

local function fixes_weapon_skill(weapon_compared, loadout)
    return weapon_compared and
        loadout.lvl ~= sc.max_lvl and
        config.settings.tooltip_item_leveling_skill_normalize;
end

-- the before side of a plan comparison is evaluated with the plan's weapon skill normalization too
local function plan_weapon_skill_flag(plan_effects)
    if plan_effects.raw.wpn_skill_to_lvl ~= 0 then
        return evaluation_flags.fix_weapon_skill_to_level;
    end
    return 0;
end

local function write_tooltip_spell_info(tooltip, spell, spell_id, loadout, effects, effects_finalized, eval_flags_plan)
    -- Set gray spell rank in upper-right corner again after custom SetSpellByID clears it
    if spell.rank ~= 0 or spell_id == spids.dodge then
        local txt_right = getglobal("GameTooltipTextRight1");
        if txt_right then
            txt_right:SetTextColor(0.50196081399918, 0.50196081399918, 0.50196081399918, 1.0);
            if spell.rank ~= 0  then
                txt_right:SetText(L["Rank"].." " .. spell.rank);
            else
                txt_right:SetText(L["Passive"]);
            end
            txt_right:Show();
        end
    end

    if __sc_frame.tooltip_frame.tooltip_num_checked == 0 or
        (config.settings.tooltip_shift_to_show and bit.band(sc.tooltip_mod, sc.tooltip_mod_flags.SHIFT) == 0) then
        return;
    end

    if config.settings.tooltip_clear_original or tooltip ~= GameTooltip or not C_Spell.DoesSpellExist(spell.base_id) then
        local txt_left = getglobal("GameTooltipTextLeft1");
        if txt_left then
            local lname = C_Spell.GetSpellName(spell.base_id);
            if not lname then
                lname = "" .. spell.base_id;
            end
            txt_left:SetTextColor(1.0, 1.0, 1.0, 1.0);
            txt_left:SetText(lname);
            txt_left:Show();
        end
    end

    local eval_flags = eval_flags_plan or 0;
    if config.settings.tooltip_display_stat_weights_effect or
        config.settings.tooltip_display_stat_weights_effect_per_sec or
        config.settings.tooltip_display_stat_weights_effect_until_oom then
        eval_flags = bit.bor(eval_flags, sc.calc.evaluation_flags.stat_weights);
    end

    if (config.settings.general_prio_multiplied_effect and bit.band(sc.tooltip_mod, sc.tooltip_mod_flags.ALT) ~= 0)
        or
        (not config.settings.general_prio_multiplied_effect and bit.band(sc.tooltip_mod, sc.tooltip_mod_flags.ALT) == 0) then
        eval_flags = bit.bor(eval_flags, sc.calc.evaluation_flags.assume_single_effect);
    end

    if bit.band(spell.flags, spell_flags.eval) ~= 0 then

        append_tooltip_header(tooltip);
        append_tooltip_spell_eval(tooltip, spell, spell_id, loadout, effects, effects_finalized, eval_flags);
        if tooltip == GameTooltip then
            live_written(tooltip_spell_id(tooltip));
        end
    else
        if (bit.band(spell.flags, spell_flags.resource_regen) ~= 0) and
            config.settings.tooltip_display_resource_regen then

            append_tooltip_header(tooltip);
            local info = calc_spell_resource_regen(spell, spell_id, loadout, effects_finalized);

            append_tooltip_resource_regen(tooltip, info, spell);

        elseif bit.band(spell.flags, spell_flags.only_threat) ~= 0 and
            (config.settings.tooltip_display_threat or
                config.settings.tooltip_display_threat_per_sec or
                config.settings.tooltip_display_threat_per_cost) then
            local info, stats = calc_spell_threat(spell, loadout, effects_finalized, eval_flags);

            append_tooltip_header(tooltip);
            append_tooltip_only_threat(tooltip, info, stats, spell, spell_id, loadout, effects_finalized);

        elseif bit.band(spell.flags, spell_flags.ehp) ~= 0 and
            config.settings.tooltip_display_ehp then

            append_tooltip_header(tooltip);
            local info = calc_effective_hp(loadout, effects_finalized);
            append_tooltip_ehp(tooltip, info, loadout, effects);
        end

        if config.settings.tooltip_display_spell_rank then
            append_tooltip_spell_rank(tooltip, spell, loadout.lvl);
        end
        if config.settings.tooltip_display_spell_id then
            add_line(
                tooltip,
                L["Spell ID"]..":",
                string.format("%d", spell_id),
                effect_color("spell_rank")
            );
        end
    end
    tooltip:Show();
end

local function item_cmp_changes_list(mask)
    local cmp_changes = sc.equipment.cmp_changes;
    local str = "";
    local separator = "";
    if bit.band(mask, cmp_changes.enchant) ~= 0 then
        str = L["enchants"];
        separator = ", ";
    end
    if bit.band(mask, cmp_changes.gems) ~= 0 then
        str = str..separator..L["gems"];
        separator = ", ";
    end
    if bit.band(mask, cmp_changes.set_bonuses) ~= 0 then
        str = str..separator..L["set bonuses"];
    end
    return str;
end

local function item_cmp_all_applied()
    return config.settings.tooltip_item_apply_gems and config.settings.tooltip_item_apply_enchant and
        config.settings.tooltip_item_apply_set_bonuses;
end

-- the counted and the not counted changes of an item comparison and what CTRL does: CTRL counts all of them, or none
-- when the settings count all; ctrl is nil where CTRL changes nothing (the calculator plan), else whether it is held
local function item_cmp_included_changes_str(included, excluded, ctrl)
    local str = "";
    local separator = "";
    if included ~= 0 then
        str = L["Included"]..": "..item_cmp_changes_list(included);
        separator = " | ";
    end
    if excluded ~= 0 then
        str = str..separator..L["Excluded"]..": "..item_cmp_changes_list(excluded);
        separator = " | ";
    end
    if ctrl == false then
        if item_cmp_all_applied() then
            if included ~= 0 then
                str = str..separator..L["CTRL: to exclude"];
            end
        elseif excluded ~= 0 then
            str = str..separator..L["CTRL: to include"];
        end
    end
    if str == "" then
        return "";
    end
    return "|cFFFF9933"..str.."|r";
end

local function signed_diff_str(diff, num_digits)
    local abs_diff = math.abs(diff);
    local diff_str;
    if abs_diff < 0.5 * 10^(-num_digits) then
        -- too small for num_digits, two significant digits instead
        local decimals = 1 - math.floor(math.log10(abs_diff));
        diff_str = string.format("%."..decimals.."f", diff):gsub("0+$", "");
    else
        diff_str = format_number(diff, num_digits);
    end
    return (diff > 0 and "+" or "")..diff_str;
end

local function calc_diff_str(diff, perc, num_digits)
    local color = diff > 0 and "|cFF21B915" or "|cFFC32C0B";
    local diff_str = signed_diff_str(diff, num_digits);
    if not perc then
        return color..diff_str.."|r";
    end
    return string.format("%s%s (%s%s%%)|r", color, diff_str, perc > 0 and "+" or "", format_number(perc, 2));
end

local function add_calc_diff_line(tooltip, lhs, before, after, num_digits, color_tag)
    if not before or not after or before == after or before == math.huge or after == math.huge then
        return false;
    end
    local perc;
    if before ~= 0 then
        perc = 100 * (after / before - 1);
        -- would display as 0.00%
        if math.abs(perc) < 0.005 then
            return false;
        end
    end
    local r, g, b = effect_color(color_tag);
    tooltip:AddDoubleLine(lhs, calc_diff_str(after - before, perc, num_digits), r, g, b, 1.0, 1.0, 1.0);
    return true;
end

-- for values that are percentages themselves: the difference in percentage, no relative change
local function add_calc_diff_perc_line(tooltip, lhs, before, after, color_tag)
    local diff = 100 * (after - before);
    -- would display as 0% with the 3 decimals of format_percentage
    if math.abs(diff) < 0.0005 then
        return false;
    end
    local color = diff > 0 and "|cFF21B915" or "|cFFC32C0B";
    local r, g, b = effect_color(color_tag);
    tooltip:AddDoubleLine(lhs, color..signed_diff_str(diff, 2).."%|r", r, g, b, 1.0, 1.0, 1.0);
    return true;
end

local function write_calc_diff_ehp_lines(tooltip, before, after)
    local hp_changed = add_calc_diff_line(
        tooltip,
        L["Health"]..":",
        before.player_hp,
        after.player_hp,
        0,
        "normal"
    );
    local dr_changed = add_calc_diff_perc_line(
        tooltip,
        L["Damage reduction"]..":",
        before.player_dr_total,
        after.player_dr_total,
        "normal"
    );
    local ehp_changed = add_calc_diff_line(
        tooltip,
        L["Effective health"]..":",
        before.ehp,
        after.ehp,
        0,
        "expectation"
    );
    return hp_changed or dr_changed or ehp_changed;
end

local function add_calc_diff_oom_lines(tooltip, before, after)
    local effect_changed = add_calc_diff_line(
        tooltip,
        after.effect_str.." "..L["until OOM"]..":",
        before.effect_until_oom,
        after.effect_until_oom,
        1,
        "effect_until_oom"
    );
    local time_changed = add_calc_diff_line(
        tooltip,
        L["Time until OOM"]..":",
        before.time_until_oom,
        after.time_until_oom,
        1,
        "time_until_oom"
    );
    return effect_changed or time_changed;
end

local function write_calc_diff_eval_lines(tooltip, before, after)
    local oom_first = config.settings.calc_fight_type == fight_types.cast_until_oom;
    local show_oom = before.mana and after.mana and
        (oom_first or config.settings.tooltip_display_cast_until_oom) and
        not (config.settings.tooltip_hide_cd_coom and after.cd);

    local changed = false;
    if show_oom and oom_first then
        changed = add_calc_diff_oom_lines(tooltip, before, after);
    end
    changed = add_calc_diff_line(
        tooltip,
        after.effect_per_sec_str..":",
        before.effect_per_sec,
        after.effect_per_sec,
        1,
        "effect_per_sec"
    ) or changed;
    changed = add_calc_diff_line(
        tooltip,
        L["Expected"]..":",
        before.expected_st,
        after.expected_st,
        1,
        "expectation"
    ) or changed;
    if before.expected ~= before.expected_st or after.expected ~= after.expected_st then
        changed = add_calc_diff_line(
            tooltip,
            L["Optimistic"]..":",
            before.expected,
            after.expected,
            1,
            "expectation"
        ) or changed;
    end
    changed = add_calc_diff_line(
        tooltip,
        after.effect_per_cost_str..":",
        before.effect_per_cost,
        after.effect_per_cost,
        2,
        "effect_per_cost"
    ) or changed;
    if show_oom and not oom_first then
        changed = add_calc_diff_oom_lines(tooltip, before, after) or changed;
    end
    return changed;
end

local function write_calc_diff_tooltip(tooltip, before, after)
    tooltip:AddLine(L["Spell changes"], 1.0, 1.0, 1.0);

    local changed;
    if after.kind == "ehp" then
        changed = write_calc_diff_ehp_lines(tooltip, before, after);
    else
        changed = write_calc_diff_eval_lines(tooltip, before, after);
    end
    if not changed then
        tooltip:AddLine(L["No change"], 0.5, 0.5, 0.5);
    end
end

-- screen pixels, nil when unknown
local function screen_px(region, val)
    val = secret_or(val, nil);
    return val and val * region:GetEffectiveScale();
end

-- before | diff | after, the after side being GameTooltip which we do not position.
-- Tooltips are clamped to the screen, so when that row does not fit left of GameTooltip
-- the before tooltip would be pushed over the diff. Then the diff goes below GameTooltip, or above
local function anchor_calc_tooltips(show_diff)
    sc_stat_calc_tooltip:ClearAllPoints();
    if not show_diff then
        sc_calc_diff_tooltip:Hide();
        sc_stat_calc_tooltip:SetPoint("TOPRIGHT", GameTooltip, "TOPLEFT");
        return;
    end
    sc_calc_diff_tooltip:ClearAllPoints();

    local space_left = screen_px(GameTooltip, GameTooltip:GetLeft());
    local before_w = screen_px(sc_stat_calc_tooltip, sc_stat_calc_tooltip:GetWidth());
    local diff_w = screen_px(sc_calc_diff_tooltip, sc_calc_diff_tooltip:GetWidth());

    if not space_left or not before_w or not diff_w or space_left >= before_w + diff_w then
        sc_calc_diff_tooltip:SetPoint("TOPRIGHT", GameTooltip, "TOPLEFT");
        sc_stat_calc_tooltip:SetPoint("TOPRIGHT", sc_calc_diff_tooltip, "TOPLEFT");
        return;
    end

    sc_stat_calc_tooltip:SetPoint("TOPRIGHT", GameTooltip, "TOPLEFT");

    local space_below = screen_px(GameTooltip, GameTooltip:GetBottom());
    local space_above = screen_px(UIParent, UIParent:GetTop());
    local top = screen_px(GameTooltip, GameTooltip:GetTop());
    if space_above and top then
        space_above = space_above - top;
    end
    local diff_h = screen_px(sc_calc_diff_tooltip, sc_calc_diff_tooltip:GetHeight());

    if space_below and diff_h and space_above and space_below < diff_h and space_above >= diff_h then
        sc_calc_diff_tooltip:SetPoint("BOTTOMLEFT", GameTooltip, "TOPLEFT");
    else
        sc_calc_diff_tooltip:SetPoint("TOPLEFT", GameTooltip, "BOTTOMLEFT");
    end
end

local function write_spell_tooltip()
    local spell_id = tooltip_spell_id(GameTooltip);

    if spell_id == clear_tooltip_refresh_id then
        spell_id = spell_id_of_cleared_tooltip;
    elseif spell_id == __sc_frame.spell_viewer_invalid_spell_id then
        spell_id = tonumber(__sc_frame.spell_id_viewer_editbox:GetText());
    elseif config.settings.tooltip_clear_original and
        (not config.settings.tooltip_shift_to_show or bit.band(sc.tooltip_mod, sc.tooltip_mod_flags.SHIFT) ~= 0) then
        --if spells[spell_id] and bit.band(spells[spell_id].flags, spell_flags.eval) ~= 0 then
        if spells[spell_id] then
            spell_id_of_cleared_tooltip = spell_id;
            --GameTooltip:ClearLines();
            --GameTooltip:SetSpellByID(clear_tooltip_refresh_id);
            return;
        end
    end

    local spell = spells[spell_id];

    if not spell then
        return;
    end

    if config.settings.tooltip_double_line then
        add_line = add_double_line;
    else
        add_line = add_single_line;
    end

    if not config.settings.general_calc_global_compare and
        (not __sc_frame.calculator_frame:IsShown() or not __sc_frame:IsShown()) then

        if spell_tooltip_cached.needs_update then
            spell_tooltip_cached.loadout,
            spell_tooltip_cached.effects,
            spell_tooltip_cached.effects_finalized = update_loadout_and_effects();
        end
        write_tooltip_spell_info(
            GameTooltip,
            spell,
            spell_id,
            spell_tooltip_cached.loadout,
            spell_tooltip_cached.effects,
            spell_tooltip_cached.effects_finalized
        );
    else

        if spell_tooltip_cached.needs_update or not spell_tooltip_cached.diffed then

            spell_tooltip_cached.loadout,
            spell_tooltip_cached.effects,
            spell_tooltip_cached.diffed,
            spell_tooltip_cached.effects_finalized,
            spell_tooltip_cached.diffed_finalized = update_loadout_and_effects_diffed_from_ui();
        end

        local before = calc_tooltip_snapshots[sc_stat_calc_tooltip];
        local after = calc_tooltip_snapshots[GameTooltip];
        before.valid = false;
        after.valid = false;

        local eval_flags_plan = plan_weapon_skill_flag(spell_tooltip_cached.diffed_finalized);
        write_tooltip_spell_info(
            GameTooltip,
            spell,
            spell_id,
            spell_tooltip_cached.loadout,
            spell_tooltip_cached.diffed,
            spell_tooltip_cached.diffed_finalized,
            eval_flags_plan
        );

        if config.settings.general_calc_secondary_tooltip and calculator_has_changes() then
            sc_stat_calc_tooltip:ClearLines();
            sc_stat_calc_tooltip:SetOwner(GameTooltip, "ANCHOR_NONE");
            local parent = sc_stat_calc_tooltip:GetParent();
            local scale = GameTooltip:GetEffectiveScale() / (parent and parent:GetEffectiveScale() or 1);
            sc_stat_calc_tooltip:SetScale(scale);

            write_tooltip_spell_info(
                sc_stat_calc_tooltip,
                spell,
                spell_id,
                spell_tooltip_cached.loadout,
                spell_tooltip_cached.effects,
                spell_tooltip_cached.effects_finalized,
                eval_flags_plan
            );

            local show_diff = before.valid and after.valid;
            if show_diff then
                sc_calc_diff_tooltip:ClearLines();
                sc_calc_diff_tooltip:SetOwner(GameTooltip, "ANCHOR_NONE");
                sc_calc_diff_tooltip:SetScale(scale * calc_diff_tooltip_scale);
                write_calc_diff_tooltip(sc_calc_diff_tooltip, before, after);
                sc_calc_diff_tooltip:Show();
            end
            anchor_calc_tooltips(show_diff);
        else
            sc_stat_calc_tooltip:Hide();
            sc_calc_diff_tooltip:Hide();
        end
    end
end

local not_melee_class =
    sc.class == sc.classes.priest or sc.class == sc.classes.mage or sc.class == sc.classes.warlock;
local not_ranged_class =
    sc.class == sc.classes.druid or sc.class == sc.classes.shaman or sc.class == sc.classes.paladin;
local not_caster_class =
    sc.class == sc.classes.warrior or sc.class == sc.classes.rogue;
local not_shield_class =
    sc.class ~= sc.classes.warrior and sc.class ~= sc.classes.paladin and sc.class ~= sc.classes.shaman;

local inv_type_to_spid_force_eval = {
    INVTYPE_AMMO = {"shoot"},
    INVTYPE_WEAPON = { "attack"},
    INVTYPE_2HWEAPON = { "attack" },
    INVTYPE_WEAPONMAINHAND = { "attack" },
    INVTYPE_WEAPONOFFHAND = { "attack" },
    INVTYPE_RANGED = { "shoot", "auto_shot", "shoot_bow" },
    INVTYPE_RANGEDRIGHT = { "shoot", "auto_shot", "shoot_bow" },
    INVTYPE_SHIELD = { "dodge" },
    INVTYPE_THROWN = { "throw" },
};

local armor_ignorable = {
    [1] = "cloth",
    [2] = "leather",
    [3] = "mail",
    [4] = "plate",
};

-- a font string's text width; secret (the widget has a secret aspect) -> an estimate from our own plain text, on the
-- wide side so columns never overlap
local function text_width(fstr, text)
    local w = fstr:GetStringWidth();
    if not is_secret(w) then
        return w;
    end
    local plain = string.gsub(string.gsub(text or "", "|c%x%x%x%x%x%x%x%x", ""), "|r", "");
    return 8 * #plain;
end

local function colored_diff_str(val, perc, num_digits)
    local val_str = format_number(val, num_digits-1);
    local perc_str = format_number(perc, num_digits).."%";

    local color;
    if not val then
        color = "|cFF21B915";
        val_str = "∞";
    elseif val == -math.huge then
        color = "|cFFC32C0B";
        val_str = "-∞";
    elseif val > 0 then
        color = "|cFF21B915";
    elseif val < 0 then
        color = "|cFFC32C0B";
    else
        color = "|cFFFFFFFF";
    end
    if not perc then
        perc_str = "∞";
    end

    if val_str == "∞" or val_str == "-∞" or val == 0 then
        return string.format("%s%s|r", color, val_str);

    else
        return string.format("%s%s|r (%s%s|r)", color, val_str, color, perc_str);
    end
end

local function make_spells_cmp_row_frames(tooltip)
    local role_tex = tooltip:CreateTexture(nil, "ARTWORK");
    role_tex:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-ROLES");
    role_tex:SetSize(16, 16);

    return {
        role_tex = role_tex,
        first_fstr = tooltip:CreateFontString(nil, "ARTWORK", "GameFontNormal"),
        second_fstr = tooltip:CreateFontString(nil, "ARTWORK", "GameFontNormal"),
    };
end

-- a spell comparison drawn on one tooltip: cmps[i] is one before / after pair, drawn under its own lhs line;
-- no_stat_diffs set on a view drops the SHIFT key hint (a view that never shows stat changes)
local function make_spells_cmp_view(tooltip, num_cmps)
    local view = {
        cmps = {},
        frames_hidden = false,
        headers = {
            first_fstr = tooltip:CreateFontString(nil, "ARTWORK", "GameFontNormal"),
            second_fstr = tooltip:CreateFontString(nil, "ARTWORK", "GameFontNormal"),
        },
        -- never shown, measures the width of a space in the tooltip's right column font
        space_fstr = tooltip:CreateFontString(nil, "ARTWORK", "GameTooltipText"),
    };
    view.space_fstr:Hide();
    for i = 1, num_cmps do
        view.cmps[i] = { len = 0, diff_list = {}, diff_str = "", included = 0, excluded = 0, uses_mana = false };
    end
    return view;
end

local function hide_spells_cmp(view)
    if view.frames_hidden then
        return;
    end
    view.frames_hidden = true;
    for _, cmp in pairs(view.cmps) do
        for _, row in ipairs(cmp.diff_list) do
            for _, frame in pairs(row.frames) do
                frame:Hide();
            end
        end
    end
    for _, v in pairs(view.headers) do
        v:Hide();
    end
end

local function compared_spells_use_mana()
    for _, k in ipairs(config.compared_spell_list()) do
        if config.settings.calc_list_use_highest_rank and spells[k] then
            k = highest_learned_rank(spells[k].base_id);
        end
        local spell = k and spells[k];
        if spell and bit.band(spell.flags, spell_flags.eval) ~= 0 and spell.power_type == powers.mana then
            return true;
        end
    end
    return false;
end

local function spells_cmp_fight_type(mod)
    local fight_type = config.settings.calc_fight_type;
    if bit.band(mod, sc.tooltip_mod_flags.ALT) ~= 0 then
        if fight_type == fight_types.repeated_casts then
            fight_type = fight_types.cast_until_oom;
        else
            fight_type = fight_types.repeated_casts;
        end
    end
    if fight_type == fight_types.cast_until_oom and not compared_spells_use_mana() then
        fight_type = fight_types.repeated_casts;
    end
    return fight_type;
end

local function spells_cmp_show_stat_diffs(mod)
    return config.settings.tooltip_item_stat_diff or bit.band(mod, sc.tooltip_mod_flags.SHIFT) ~= 0;
end

local function spells_cmp_stat_diffs(cmp, loadout, effects_before, effects_after)
    effects_finalize_forced(loadout, effects_after);
    cmp.diff_str = stats_diff_format(loadout, effects_before, effects_after);
end

-- rows i + 1, ... for spell k, returns the last row
local function spells_cmp_add_spell(cmp, i, tooltip, k, fight_type, loadout, effects_before, effects_after, eval_flags)
    local spell = spells[k];
    if bit.band(spell.flags, spell_flags.eval) ~= 0 then

        i = i + 1;
        cmp.diff_list[i] = cmp.diff_list[i] or { frames = make_spells_cmp_row_frames(tooltip) };

        spell_diff(cmp.diff_list[i], fight_type, spell, k, loadout, effects_before, effects_after, eval_flags);

        -- for spells with both heal and dmg
        if spell.healing_version then
            i = i + 1;
            cmp.diff_list[i] = cmp.diff_list[i] or { frames = make_spells_cmp_row_frames(tooltip) };

            spell_diff(cmp.diff_list[i], fight_type, spell.healing_version, k, loadout, effects_before, effects_after, eval_flags);
        end
    elseif bit.band(spell.flags, spell_flags.ehp) ~= 0 then

        i = i + 1;
        cmp.diff_list[i] = cmp.diff_list[i] or { frames = make_spells_cmp_row_frames(tooltip) };

        ehp_diff(cmp.diff_list[i], loadout, effects_before, effects_after, eval_flags);
    end
    return i;
end

-- the comparison list's spells after row i; skip_unusable_attacks drops Attack / Shoot / Throw the class cannot use
local function spells_cmp_list(cmp, i, tooltip, fight_type, loadout, effects_before, effects_after, eval_flags, skip_unusable_attacks)
    cmp.uses_mana = false;
    for _, k in ipairs(config.compared_spell_list()) do
        if config.settings.calc_list_use_highest_rank and spells[k] then
            k = highest_learned_rank(spells[k].base_id);
        end
        if skip_unusable_attacks then
            if ((k == spids.shoot or k == spids.throw) and not_ranged_class) or
               (k == spids.attack and not_melee_class) then
                k = nil;
            end
        end
        if k and spells[k] then
            if bit.band(spells[k].flags, spell_flags.eval) ~= 0 and spells[k].power_type == powers.mana then
                cmp.uses_mana = true;
            end
            i = spells_cmp_add_spell(cmp, i, tooltip, k, fight_type, loadout, effects_before, effects_after, eval_flags);
        end
    end
    cmp.len = i;
end

local function spells_cmp_neutral(view, num_cmps)
    for c = 1, num_cmps do
        local cmp = view.cmps[c];
        for i = 1, cmp.len do
            local diff = cmp.diff_list[i];
            if diff.effect ~= 0 or diff.effect_timed ~= 0 then
                return false;
            end
        end
    end
    return true;
end

-- The only reliable way to get alignment on comparison numbers to be nicely aligned
-- is to set them as frame objects because monospaced fonts seem to be broken ingame
-- Per cmp: lhs (its first line, the column headers sit on the first cmp's), attack_tex / ranged_tex (shown instead of
-- the spell icon on Attack / ranged attack rows)
local function write_spells_cmp(tooltip, view, num_cmps, mod, loadout, fight_type, show_stat_diffs)

    local header2;
    local header3;
    local fight_type_str;
    local color_tag;
    local mode_switch_tip;
    if fight_type == fight_types.repeated_casts then
        header2 = L["Effect"];
        header3 = L["Per sec"];
        fight_type_str = L["Repeated casts"];
        color_tag = "effect_per_sec";
        mode_switch_tip = L["ALT: Cast until OOM"];
    else
        header2 = L["Effect"].."  ";
        header3 = L["Duration (s)"];
        fight_type_str = L["Cast until OOM"];
        color_tag = "effect_until_oom";
        mode_switch_tip = L["ALT: Repeated casts"];
    end

    view.headers.first_fstr:SetText(header2);
    view.headers.second_fstr:SetText(header3);

    for _, v in pairs(view.headers) do
        v:SetParent(tooltip);
        v:Show();
        v:SetTextColor(effect_color(color_tag));
    end

    -- add a certain minimum width to the tooltip so there is enough clearance for the diff columns
    tooltip:AddLine(
        "                                                                                      "
    );
    tooltip:AddDoubleLine(sc.core.addon_name,
        string.format("%s %s%d|r | %s",
            L["Target level"],
            color_by_lvl_diff(loadout.lvl, loadout.target_lvl),
            loadout.target_lvl,
            fight_type_str),
        1, 1, 1,
        1, 1, 1);

    tooltip:AddDoubleLine(view.cmps[1].lhs,
        " ",
        1, 1, 1,
        effect_color(color_tag));

    local min_width = 95;
    local column_gap = 10;

    -- each column as wide as its widest text; anchors to tooltip lines left from the last show make the width secret
    -- when those lines are secret
    view.headers.first_fstr:ClearAllPoints();
    view.headers.second_fstr:ClearAllPoints();
    local first_w = text_width(view.headers.first_fstr, header2);
    local second_w = text_width(view.headers.second_fstr, header3);
    for c = 1, num_cmps do
        local cmp = view.cmps[c];
        for i = 1, cmp.len do
            local diff = cmp.diff_list[i];
            local first_txt = colored_diff_str(diff.effect, diff.effect_changed_perc, 2);
            local second_txt = "";
            if not diff.tank_like then
                second_txt = colored_diff_str(diff.effect_timed, diff.effect_timed_changed_perc, 2);
            end
            diff.frames.first_fstr:ClearAllPoints();
            diff.frames.second_fstr:ClearAllPoints();
            diff.frames.first_fstr:SetText(first_txt);
            diff.frames.second_fstr:SetText(second_txt);
            first_w = math.max(first_w, text_width(diff.frames.first_fstr, first_txt));
            second_w = math.max(second_w, text_width(diff.frames.second_fstr, second_txt));
        end
    end
    local offset_to_first = math.max(min_width, second_w + column_gap);
    local offset_to_role_icon = offset_to_first + math.max(min_width, first_w + column_gap);

    -- the right side of each row is blank space as wide as the columns and the role icon, so the tooltip makes room
    -- for them next to the spell names
    -- a secret width: assume narrow spaces, the tooltip comes out wider rather than the columns overlapping the names
    view.space_fstr:SetText("          ");
    local space_w = secret_or(view.space_fstr:GetStringWidth(), 30) / 10;
    local columns_pad = string.rep(" ", math.ceil((offset_to_role_icon + 10 + 18) / math.max(space_w, 1)));

    local tooltip_name = tooltip:GetName();
    local rhs_txt = _G[tooltip_name .. "TextRight" .. tooltip:NumLines()];
    view.headers.second_fstr:SetPoint("RIGHT", rhs_txt, "RIGHT", 0, 0);
    view.headers.first_fstr:SetPoint("RIGHT", rhs_txt, "RIGHT", -offset_to_first, 0);

    local uses_mana = false;
    -- one line for all compared slots: whether a category is counted depends on the settings only
    local included, excluded = 0, 0;
    for c = 1, num_cmps do
        local cmp = view.cmps[c];
        if c > 1 then
            tooltip:AddDoubleLine(cmp.lhs, " ", 1, 1, 1);
        end
        for i = 1, cmp.len do
            local diff = cmp.diff_list[i];
            local spell_texture_str = "|T" .. diff.tex .. ":16:16:0:0|t "

            -- false: a weapon attack without its weapon's icon
            local weapon_tex;
            if diff.id == sc.auto_attack_spell_id then
                weapon_tex = cmp.attack_tex or false;
            elseif diff.id == spids.auto_shot or diff.id == spids.shoot or diff.id == spids.throw then -- hunter ranged auto attack
                weapon_tex = cmp.ranged_tex or false;
            end
            if weapon_tex then
                tooltip:AddDoubleLine(string.format("  |T%s:16:16:0:0|t  %s", weapon_tex, diff.disp), columns_pad);
            elseif weapon_tex == false then
                tooltip:AddDoubleLine(string.format("  %s %s", spell_texture_str, diff.disp), columns_pad);
            else
                tooltip:AddDoubleLine(string.format("  %s%s", spell_texture_str, diff.extra), columns_pad);
            end

            rhs_txt = _G[tooltip_name .. "TextRight" .. tooltip:NumLines()];
            diff.frames.second_fstr:SetPoint("RIGHT", rhs_txt, "RIGHT", 0, 0);
            diff.frames.first_fstr:SetPoint("RIGHT", rhs_txt, "RIGHT", -offset_to_first, 0);


            if diff.heal_like then
                diff.frames.role_tex:SetTexCoord(0.25, 0.5, 0.0, 0.25);
            elseif diff.tank_like then
                diff.frames.role_tex:SetTexCoord(0.0, 0.25, 0.25, 0.5);
            else
                diff.frames.role_tex:SetTexCoord(0.25, 0.5, 0.25, 0.5);
            end
            diff.frames.role_tex:SetPoint("RIGHT", rhs_txt, "RIGHT", -offset_to_role_icon - 10, 0);
            for k, v in pairs(diff.frames) do
                v:SetParent(tooltip);
                v:Show();
            end
        end

        if show_stat_diffs then
            tooltip:AddLine(cmp.diff_str);
        end
        uses_mana = uses_mana or cmp.uses_mana;
        included = bit.bor(included, cmp.included);
        excluded = bit.bor(excluded, cmp.excluded);
    end
    if (included ~= 0 or excluded ~= 0) and config.settings.tooltip_item_included_changes then
        local ctrl;
        if view.ctrl_toggles_changes then
            ctrl = bit.band(mod, sc.tooltip_mod_flags.CTRL) ~= 0;
        end
        local included_str = item_cmp_included_changes_str(included, excluded, ctrl);
        if included_str ~= "" then
            tooltip:AddLine(included_str);
        end
    end
    if config.settings.tooltip_item_key_hints then
        local hint = "";
        if not show_stat_diffs and not view.no_stat_diffs then
            hint = L["SHIFT: Stat changes"];
        end
        if uses_mana and bit.band(mod, sc.tooltip_mod_flags.ALT) == 0 then
            hint = hint == "" and mode_switch_tip or hint .. " | " .. mode_switch_tip;
        end
        if hint ~= "" then
            tooltip:AddLine(hint, 1, 0.6, 0.2);
        end
    end
    view.frames_hidden = false;
    tooltip:Show();
end

local empty_tex = "Interface\\Buttons\\UI-Quickslot2";

local function make_item_tooltip_data(tooltip)
    local data = make_spells_cmp_view(tooltip, 2);
    data.ctrl_toggles_changes = true;
    data.tooltip_item_link_last = "";
    data.item_tooltip_effects_update_id = 0;
    data.new_item = {};
    data.old_item1 = {};
    data.old_item2 = {};
    return data;
end

local new_items_buffer, old_items_buffer = {}, {};
local knocked_slots = {};


-- need two separate because both these tooltips may be open at same time
local game_tooltip_item_cmp = make_item_tooltip_data(GameTooltip);
local ref_tooltip_item_cmp = make_item_tooltip_data(ItemRefTooltip);

local function item_wpn_skill_change(should_fix_wpn_skill, loadout, old_item, new_item, fmt)
    if config.settings.tooltip_item_weapon_skill then
        if should_fix_wpn_skill then
            return string.format(" %s: %d",
                L["Skill as"],
                loadout.lvl * 5
            );
        elseif new_item.wpn_skill ~= old_item.wpn_skill then
            return string.format(fmt,
                L["Skill"],
                old_item.wpn_skill,
                new_item.wpn_skill);
        end
    end
    return "";
end

local function write_item_tooltip(tooltip, mod, mod_change, item_link)


    -- Try multiple checks for early exit if don't want to commit to a diff calculation
    if config.settings.tooltip_shift_to_show and bit.band(mod, sc.tooltip_mod_flags.SHIFT) == 0 then
        return;
    end
    local tt;
    if tooltip == GameTooltip then
        tt = game_tooltip_item_cmp;
    elseif tooltip == ItemRefTooltip then
        tt = ref_tooltip_item_cmp;
    else
        return;
    end

    if not item_link then
        _, tt.new_item.link = tooltip:GetItem();
    else
        tt.new_item.link = item_link;
    end
    tt.new_item.id = nil;
    if tt.new_item.link then
        local link_fields = tt.new_item.link:match("item:(.+)");
        if not link_fields then
            return;
        end
        local item_id, enchant_id, gem1, gem2, gem3, gem4, suffix_id =
            strsplit(":", link_fields); -- works for link from SetHyperLink link too
        tt.new_item.id = tonumber(item_id);
        tt.new_item.suffix_id = tonumber(suffix_id);
        tt.new_item.enchant_id = tonumber(enchant_id);
        tt.new_item.gem1 = tonumber(gem1);
        tt.new_item.gem2 = tonumber(gem2);
        tt.new_item.gem3 = tonumber(gem3);
        tt.new_item.gem4 = tonumber(gem4);

    else
        return;
    end

    _, _, tt.new_item.quality, tt.new_item.ilvl, _, _, _, _, tt.new_item.inv_type, tt.new_item.tex, _, tt.new_item.class_id, tt.new_item.subclass_id =
        C_Item.GetItemInfo(tt.new_item.link);

    if not tt.new_item.inv_type or
        not tt.new_item.tex or
        not tt.new_item.quality or tt.new_item.quality < config.settings.tooltip_item_quality_threshold then
        return;
    end
    local cmp_slots = inv_type_to_slot_ids[tt.new_item.inv_type];
    if not cmp_slots then
        return;
    end

    if config.settings.tooltip_item_smart and tt.new_item.class_id == 4 then
        if tt.new_item.subclass_id == 1 and not_caster_class and tt.new_item.inv_type ~= "INVTYPE_CLOAK" then
            -- cloth
            return;
        end
    end
    if config.settings.tooltip_item_ignore_unequippable then
        if tt.new_item.class_id == 2 and
            bit.band(sc.equippable_weapons_mask, bit.lshift(1, tt.new_item.subclass_id)) == 0 then
            return;
        elseif tt.new_item.class_id == 4 and
            bit.band(sc.equippable_armors_mask, bit.lshift(1, tt.new_item.subclass_id)) == 0 then
            return;
        end
    end

    if tt.new_item.class_id == 4 then
        local key = armor_ignorable[tt.new_item.subclass_id];
        if key and config.settings["tooltip_item_ignore_"..key] then
            return;
        end
    end

    if tt.new_item.class_id == 2 then
        if __spellcoda_debug__ and not (sc.weapons or sc.scaled_weapons)[tt.new_item.id] then
            tooltip:AddLine(L["Weapon missing from SpellCoda data, parsing tooltip instead"], 1, 0.2, 0.2);
        end
        if not weapon_stats(tt.new_item) then
            -- comparing would treat the weapon as doing no damage
            tooltip:AddLine(L["SpellCoda failed to read the weapon's damage"], 1, 0.2, 0.2);
            return;
        end
    elseif tt.new_item.class_id == 6 and not ammo_dps(tt.new_item) then
        tooltip:AddLine(L["SpellCoda failed to read the ammo's damage"], 1, 0.2, 0.2);
        return;
    end

    local loadout, effects, effects_finalized, update_id = update_loadout_and_effects();
    local updated = update_id > tt.item_tooltip_effects_update_id;
    tt.item_tooltip_effects_update_id = update_id;

    if tt.new_item.id == loadout.items[cmp_slots[1]] or
        (cmp_slots[2] and tt.new_item.id == loadout.items[cmp_slots[2]]) then
        return;
    end

    local fight_type = spells_cmp_fight_type(mod);

    -- "On next attack" spells eval the entire attack instead of net gain
    local eval_flags = bit.bor(sc.overlay.overlay_eval_flags(), evaluation_flags.expectation_of_self);
    local should_fix_wpn_skill = fixes_weapon_skill(tt.new_item.class_id == 2, loadout);

    if should_fix_wpn_skill then
        eval_flags = bit.bor(eval_flags, evaluation_flags.fix_weapon_skill_to_level);
    end

    local show_stat_diffs = spells_cmp_show_stat_diffs(mod);
    local apply_gems = config.settings.tooltip_item_apply_gems;
    local apply_enchant = config.settings.tooltip_item_apply_enchant;
    local apply_set_bonuses = config.settings.tooltip_item_apply_set_bonuses;
    if bit.band(mod, sc.tooltip_mod_flags.CTRL) ~= 0 then
        local all = not item_cmp_all_applied();
        apply_gems, apply_enchant, apply_set_bonuses = all, all, all;
    end

    --local effects_diffed = sc.loadouts.diffed;
    local effects_diffed = tooltip_effects_diffed;
    -- TODO: might want to compare item link string
    if tt.tooltip_item_link_last ~= tt.new_item.link or updated or mod_change then
        -- actual evaluation update step and overwrites cache

        for item_fits_in_slot, slot in pairs(cmp_slots) do
            local slot_cmp = tt.cmps[item_fits_in_slot];
            local old_item;
            if item_fits_in_slot > 1 then
                old_item = tt.old_item2;
            else
                old_item = tt.old_item1;
            end
            --old_item.link = GetInventoryItemLink("player", slot);
            --old_item.id = GetInventoryItemID("player", slot);
            old_item.link = loadout.item_links[slot];
            old_item.id = loadout.items[slot];

            if write_item_info_from_link(old_item, old_item.link) then
                old_item.tex = select(5, C_Item.GetItemInfoInstant(old_item.link)) or empty_tex;
            else
                old_item.tex = empty_tex;
            end

            local slot_knocked_out;

            local inv = tt.new_item.inv_type;
            if inv == "INVTYPE_2HWEAPON" then
                -- 2H knocks out offhand
                slot_knocked_out = slots.SecondaryHandSlot;


            elseif
                inv == "INVTYPE_WEAPONOFFHAND" or
                inv == "INVTYPE_SHIELD"  or
                inv == "INVTYPE_HOLDABLE" or
                (inv == "INVTYPE_WEAPON" and slot == slots.SecondaryHandSlot) then

                local mh_link = loadout.item_links[slots.MainHandSlot];
                if mh_link and select(4, C_Item.GetItemInfoInstant(mh_link)) == "INVTYPE_2HWEAPON" then
                    -- offhand knocks out 2H
                    slot_knocked_out = slots.MainHandSlot;
                end
            end

            if slot_knocked_out then
                -- new is empty
                new_items_buffer[slot_knocked_out] = {};

                local knocked_slot_data = {};
                old_items_buffer[slot_knocked_out] = knocked_slot_data;

                knocked_slot_data.link = loadout.item_links[slot_knocked_out];
                knocked_slot_data.id = loadout.items[slot_knocked_out];
                if write_item_info_from_link(knocked_slot_data, knocked_slot_data.link) then
                    knocked_slot_data.tex = select(5, C_Item.GetItemInfoInstant(knocked_slot_data.link)) or empty_tex;
                else
                    knocked_slot_data.tex = empty_tex;
                end

                -- track knock slot for 1 and 2 so it can be displayed appropriately
                knocked_slots[item_fits_in_slot] = {slot_knocked_out, knocked_slot_data.tex};
            else
                knocked_slots[item_fits_in_slot] = nil;
            end
            old_items_buffer[slot] = old_item;
            new_items_buffer[slot] = tt.new_item;

            cpy_effects(effects_diffed, effects);
            slot_cmp.included, slot_cmp.excluded = apply_items_cmp(
                loadout, effects_diffed, new_items_buffer, old_items_buffer,
                apply_gems, apply_enchant, apply_set_bonuses
            );
            -- Do a special thing here were we get weapon skill before and after for this slot 
            -- for displaying purposes, not in the context of any spell
            old_item.wpn_skill = wpn_skill_for_slot(loadout, effects, slot, old_item.subclass_id);
            tt.new_item.wpn_skill = wpn_skill_for_slot(loadout, effects_diffed, slot, tt.new_item.subclass_id);

            old_items_buffer[slot] = nil;
            new_items_buffer[slot] = nil;
            if slot_knocked_out then
                new_items_buffer[slot_knocked_out] = nil;
                old_items_buffer[slot_knocked_out] = nil;
            end

            if show_stat_diffs then
                spells_cmp_stat_diffs(slot_cmp, loadout, effects_finalized, effects_diffed);
            end

            local i = 0;
            slot_cmp.len = 0;

            if config.settings.tooltip_item_smart and inv_type_to_spid_force_eval[tt.new_item.inv_type] then
                for _, spid_id in pairs(inv_type_to_spid_force_eval[tt.new_item.inv_type]) do
                    local k = spids[spid_id];
                    if ((k == spids.shoot or k == spids.throw) and not_ranged_class) or
                       (k == spids.attack and not_melee_class) or
                       (k == spids.dodge and not_shield_class) then
                        k = nil;
                    end

                    if k and spells[k] and not config.compared_spells_contains(k) then
                        i = spells_cmp_add_spell(slot_cmp, i, tooltip, k, fight_type, loadout,
                            effects_finalized, effects_diffed, eval_flags);
                    end
                end
            end

            spells_cmp_list(slot_cmp, i, tooltip, fight_type, loadout, effects_finalized, effects_diffed,
                eval_flags, config.settings.tooltip_item_smart);
        end
    end

    tt.tooltip_item_link_last = tt.new_item.link;

    -- abort if no spells or all diffs are 0
    if spells_cmp_neutral(tt, #cmp_slots) then
        return;
    end

    local cmp1 = tt.cmps[1];
    local wpn_skill_change = item_wpn_skill_change(should_fix_wpn_skill, loadout, tt.old_item1, tt.new_item, " %s: %d -> %d");
    if knocked_slots[1] then
        local knock_slot = knocked_slots[1][1];
        local knock_tex = knocked_slots[1][2];
        cmp1.lhs = string.format("|cFF4682B4|T%s:16:16:0:0|t|T%s:16:16:0:0|t -> |T%s:16:16:0:0|t|T%s:16:16:0:0|t%s|r",
            (knock_slot == slots.MainHandSlot and knock_tex) or tt.old_item1.tex,
            (knock_slot == slots.MainHandSlot and tt.old_item1.tex) or knock_tex,
            (knock_slot == slots.MainHandSlot and empty_tex) or tt.new_item.tex,
            (knock_slot == slots.MainHandSlot and tt.new_item.tex) or empty_tex,
            wpn_skill_change
        );
    else
        cmp1.lhs = string.format("|cFF4682B4|T%s:16:16:0:0|t -> |T%s:16:16:0:0|t%s|r",
            tt.old_item1.tex,
            tt.new_item.tex,
            wpn_skill_change
        );
    end

    if cmp_slots[2] then
        wpn_skill_change = item_wpn_skill_change(should_fix_wpn_skill, loadout, tt.old_item2, tt.new_item, "%s: %d -> %d");
        if knocked_slots[2] then
            tt.cmps[2].lhs = string.format("|cFF4682B4|T%s:16:16:0:0|t|T%s:16:16:0:0|t-> |T%s:16:16:0:0|t|T%s:16:16:0:0|t%s|r",
                empty_tex,
                tt.old_item2.tex,
                empty_tex,
                tt.new_item.tex,
                wpn_skill_change);
        else
            tt.cmps[2].lhs = string.format("|cFF4682B4|T%s:16:16:0:0|t -> |T%s:16:16:0:0|t%s|r",
                tt.old_item2.tex,
                tt.new_item.tex,
                wpn_skill_change);
        end
    end

    for c, slot in ipairs(cmp_slots) do
        tt.cmps[c].attack_tex = slot == slots.MainHandSlot and tt.new_item.tex or nil;
        tt.cmps[c].ranged_tex = slot == slots.RangedSlot and tt.new_item.tex or nil;
    end

    write_spells_cmp(tooltip, tt, #cmp_slots, mod, loadout, fight_type, show_stat_diffs);
end

-- the calculator plan's comparison: before is the current state, after the plan; one view per fight type, filled
-- when plan_spells_counts brings new data (update_calc_list) and reused by the tooltip and the text until the next
local plan_cmp_views = {
    [fight_types.repeated_casts] = make_spells_cmp_view(GameTooltip, 1),
    [fight_types.cast_until_oom] = make_spells_cmp_view(GameTooltip, 1),
};
for _, view in pairs(plan_cmp_views) do
    view.no_stat_diffs = true;
end
local plan_cmp_generation = 0;
local plan_attack_slots = { slots.MainHandSlot, slots.RangedSlot };
local plan_result_parts = {};

local function plan_eval_flags()
    return bit.bor(sc.overlay.overlay_eval_flags(), evaluation_flags.expectation_of_self);
end

local function fill_plan_cmp(fight_type, loadout, effects_before, effects_after, eval_flags)
    local view = plan_cmp_views[fight_type];
    eval_flags = bit.bor(eval_flags, plan_weapon_skill_flag(effects_after));
    spells_cmp_list(view.cmps[1], 0, GameTooltip, fight_type, loadout, effects_before, effects_after, eval_flags, false);
    view.generation = plan_cmp_generation;
    return view;
end

-- the view of fight_type with the latest data
local function plan_cmp_current(fight_type)
    local view = plan_cmp_views[fight_type];
    if view.generation ~= plan_cmp_generation then
        local loadout, _, _, effects_before, effects_after = update_loadout_and_effects_diffed_from_ui();
        fill_plan_cmp(fight_type, loadout, effects_before, effects_after, plan_eval_flags());
    end
    return view;
end

-- new data for the plan's comparison, with the setting's fight type: returns how many rows get better and worse (by
-- the effect until OOM and for EHP, else by the effect per second; changes that show as 0.0 and 0.00% count as neither) and
-- the rows' numbers exactly as the tooltip shows them, as one string, to tell whether anything shown changed
local function plan_spells_counts(loadout, effects_before, effects_after, eval_flags)
    plan_cmp_generation = plan_cmp_generation + 1;
    local fight_type = spells_cmp_fight_type(0);
    local cmp = fill_plan_cmp(fight_type, loadout, effects_before, effects_after, eval_flags).cmps[1];
    local better, worse = 0, 0;
    for i = 1, cmp.len do
        local diff = cmp.diff_list[i];
        local v, perc = diff.effect_timed, diff.effect_timed_changed_perc;
        if diff.tank_like or fight_type == fight_types.cast_until_oom then
            v, perc = diff.effect, diff.effect_changed_perc;
        end
        if not v or v >= 0.05 or (v > 0 and perc and perc >= 0.005) then
            better = better + 1;
        elseif v <= -0.05 or (v < 0 and perc and perc <= -0.005) then
            worse = worse + 1;
        end
        plan_result_parts[i] = diff.id.." "..colored_diff_str(diff.effect, diff.effect_changed_perc, 2)..
            " "..colored_diff_str(diff.effect_timed, diff.effect_timed_changed_perc, 2);
    end
    return better, worse, table.concat(plan_result_parts, ",", 1, cmp.len);
end

-- the plan as an item comparison: the icons of the weapons it puts in on their attack rows, no weapon skill line
-- (item tooltips only) and no stat changes (the Stats box has them)
local function write_plan_spells_tooltip(tooltip, mod)
    for _, view in pairs(plan_cmp_views) do
        hide_spells_cmp(view);
    end

    local fight_type = spells_cmp_fight_type(mod);
    local view = plan_cmp_current(fight_type);
    local cmp = view.cmps[1];

    local items_plan = __sc_frame.calculator_frame.items.working;
    cmp.lhs = "|cFF4682B4"..L["Before"].." -> "..L["After"].."|r";
    cmp.included = sc.loadouts.diffed_item_changes();
    cmp.attack_tex = nil;
    cmp.ranged_tex = nil;
    for _, slot in ipairs(plan_attack_slots) do
        local new_item = items_plan[slot];
        if new_item and new_item.id then
            local _, _, _, _, new_tex, new_class = C_Item.GetItemInfoInstant(new_item.id);
            if new_class == 2 then
                if slot == slots.MainHandSlot then
                    cmp.attack_tex = new_tex;
                else
                    cmp.ranged_tex = new_tex;
                end
            end
        end
    end

    write_spells_cmp(tooltip, view, 1, mod, update_loadout_and_effects_diffed_from_ui(), fight_type, false);
end

-- the plan's comparison as text, one line per row
local function plan_spells_text(mod)
    local fight_type = spells_cmp_fight_type(mod);
    local cmp = plan_cmp_current(fight_type).cmps[1];

    local lines = {};
    local included = sc.loadouts.diffed_item_changes();
    if config.settings.tooltip_item_included_changes and included ~= 0 then
        lines[1] = item_cmp_included_changes_str(included, 0);
    end
    if fight_type == fight_types.repeated_casts then
        lines[#lines + 1] = string.format("%s: %s | %s", L["Repeated casts"], L["Effect"], L["Per sec"]);
    else
        lines[#lines + 1] = string.format("%s: %s | %s", L["Cast until OOM"], L["Effect"], L["Duration (s)"]);
    end
    for i = 1, cmp.len do
        local diff = cmp.diff_list[i];
        local timed = "";
        if not diff.tank_like then
            timed = " | "..colored_diff_str(diff.effect_timed, diff.effect_timed_changed_perc, 2);
        end
        lines[#lines + 1] = string.format("%s: %s%s",
            diff.disp, colored_diff_str(diff.effect, diff.effect_changed_perc, 2), timed);
    end
    return table.concat(lines, "\n");
end

local function on_clear_tooltip(tooltip)
    if tooltip == GameTooltip then
        drop_live_lines();
        hide_spells_cmp(game_tooltip_item_cmp);
        for _, view in pairs(plan_cmp_views) do
            hide_spells_cmp(view);
        end
    elseif tooltip == ItemRefTooltip then
        hide_spells_cmp(ref_tooltip_item_cmp);
    end
end

local tooltip_update_cd = 1.0;
local last_needs_update_time = 0;

local function on_hide_tooltip(tooltip)
    if tooltip == GameTooltip then
        drop_live_lines();
    end
    sc_stat_calc_tooltip:Hide();
    sc_calc_diff_tooltip:Hide();
end

local function on_show_tooltip(tooltip)
    local t = GetTime();
    if t > last_needs_update_time + tooltip_update_cd then
        spell_tooltip_cached.needs_update = true;
        last_needs_update_time = t;
    end
end

local function on_show_tooltip_legacy(tooltip)
    local spell_name, _ = tooltip:GetSpell();
    if not spell_name then
        -- Attack tooltip may be a dummy, so link it to its actual spell id
        local attack_lname = C_Spell.GetSpellName(sc.auto_attack_spell_id);
        local txt = getglobal("GameTooltipTextLeft1");
        if txt and txt:GetText() == attack_lname then
            tooltip:SetSpellByID(sc.auto_attack_spell_id);
        end
    end
    on_show_tooltip(tooltip);
end

tooltip_export.sort_stat_weights                = sort_stat_weights;
tooltip_export.format_bounce_spell              = format_bounce_spell;
tooltip_export.write_spell_tooltip              = write_spell_tooltip;
tooltip_export.write_item_tooltip               = write_item_tooltip;
tooltip_export.update_tooltip                   = update_tooltip;
tooltip_export.append_tooltip_spell_rank        = append_tooltip_spell_rank;
tooltip_export.eval_mode_scroll_fn              = eval_mode_scroll_fn;
tooltip_export.on_clear_tooltip                 = on_clear_tooltip;
tooltip_export.plan_spells_counts               = plan_spells_counts;
tooltip_export.plan_spells_text                 = plan_spells_text;
tooltip_export.write_plan_spells_tooltip        = write_plan_spells_tooltip;
tooltip_export.on_show_tooltip                  = on_show_tooltip;
tooltip_export.on_show_tooltip_legacy           = on_show_tooltip_legacy;
tooltip_export.on_hide_tooltip                  = on_hide_tooltip;
tooltip_export.refresh_live_lines               = refresh_live_lines;
tooltip_export.item_cmp_included_changes_str   = item_cmp_included_changes_str;


sc.tooltip                               = tooltip_export;
