local _, sc                = ...;

local class                 = sc.class;
local config                = sc.config;
local apply_effect          = sc.loadouts.apply_effect;
local apply_proc            = sc.loadouts.apply_proc;
---------------------------------------------------------------------------------------------------
local talents_export        = {};

local expansion_short = "classic";
local talent_code_prefix = "";
local talent_code_suffix = "";
if sc.utils.client_matches(sc.client_flags.tbc) then
    expansion_short = "tbc";
elseif sc.utils.client_matches(sc.client_flags.forever) then
    expansion_short = "forever";
    -- wowhead's talent tree version, hashVersion in its forever calculator data
    talent_code_prefix = "vgakgd";
    talent_code_suffix = "t0";
end

local function wowhead_talent_link(code)
    local lowercase_class = string.lower(class);
    return "https://wowhead.com/"..expansion_short.."/talent-calc/" .. lowercase_class .. "/" .. talent_code_prefix .. code;
end

local function wowhead_talent_code_from_url(link)
    -- forever links append the talent allocation order as one more path segment after the code
    local code = link:match("talent%-calc/[^/]+/([^/]*)") or link:match("[^/]*$");
    if talent_code_prefix ~= "" then
        -- any tree version: "v2" or letters
        code = code:match("^v%a+(.*)$") or code:match("^v%d(.*)$") or code;
    end
    return code;
end

local talent_trees;
local talent_rank;
local talents_staged;
local talents_readable;
if sc.talent_ranks then
    talent_trees = sc.talent_order;
    talent_rank = function(tree, talent_index)
        local _, _, _, _, pts = GetTalentInfo(tree, talent_index);
        return pts;
    end;
    talents_staged = function()
        return false;
    end;
    talents_readable = function()
        return true;
    end;
else
    talent_trees = sc.talent_nodes;
    -- no active config during loading screens, C_Traits errors on a nil config id
    talents_readable = function()
        return C_ClassTalents.GetActiveConfigID() ~= nil;
    end;
    -- currentRank includes staged (uncommitted) points
    talent_rank = function(_, node_id)
        local node = C_Traits.GetNodeInfo(C_ClassTalents.GetActiveConfigID(), node_id);
        return node and node.currentRank or 0;
    end;
    talents_staged = function()
        return C_Traits.ConfigHasStagedChanges(C_ClassTalents.GetActiveConfigID());
    end;
end

-- ranks[tree*100 + j] of a talent code, the talents without points left out
local function talent_code_ranks(code)
    local ranks = {};
    local tree_index = 1;
    local talent_index = 1;
    for c in code:match("^[^_]*"):gmatch(".") do
        if c == "-" then
            tree_index = tree_index + 1;
            talent_index = 1;
        elseif tonumber(c) then
            if tonumber(c) > 0 then
                ranks[tree_index*100 + talent_index] = tonumber(c);
            end
            talent_index = talent_index + 1;
        end
    end
    return ranks;
end

local function talent_code_from_ranks(ranks)
    local talent_code = "";

    local sub_codes = { "", "", "" };
    for i = 1, 3 do
        for j = 1, #talent_trees[i] do
            sub_codes[i] = sub_codes[i]..tostring(ranks[i*100 + j] or 0);
        end
        sub_codes[i] = sub_codes[i]:gsub("0+$", "");
    end
    if sub_codes[2] == "" and sub_codes[3] == "" then
        talent_code = sub_codes[1];
    elseif sub_codes[2] == "" then
        talent_code = sub_codes[1] .. "--" .. sub_codes[3];
    elseif sub_codes[3] == "" then
        talent_code = sub_codes[1] .. "-" .. sub_codes[2];
    else
        talent_code = sub_codes[1] .. "-" .. sub_codes[2] .. "-" .. sub_codes[3];
    end

    if talent_code == "" then
        return "_";
    end
    return talent_code .. "_" .. talent_code_suffix;
end

local function wowhead_talent_code()
    local ranks = {};
    for i = 1, 3 do
        -- NOTE: GetNumTalents(i) will return 0 on early calls after logging in,
        --       but works fine after reload
        for j, v in ipairs(talent_trees[i]) do
            ranks[i*100 + j] = talent_rank(i, v);
        end
    end
    return talent_code_from_ranks(ranks);
end

-- Talent trees for the picker: layout.trees[tree] = {name, icon, talents = {[j] = talent}}, layout.by_idx[idx] = talent,
-- talent = {idx, tree, row, col, max_rank, gate, spell, requires_all = {idx}, requires_any = {idx}}, plus entry_id
-- (Forever: the trait entry) or name, icon and rank_spells (one spell per rank).
-- gate: points the tree needs in the rows above. A prerequisite counts once it has all its ranks.
local build_talent_layout;
if sc.talent_nodes then
    local trait_edge_sufficient = 2;
    local trait_edge_required = 3;

    build_talent_layout = function()
        local view_config = Constants.TraitConsts.VIEW_TRAIT_CONFIG_ID;
        local spec_id = C_SpecializationInfo.GetSpecializationInfo(1);
        local tree_id = spec_id and C_ClassTalents.GetTraitTreeForSpec(spec_id);
        if not tree_id then
            return nil;
        end
        -- the talent viewer's own config, at nothing spent its conditions give the full gate
        C_ClassTalents.InitializeViewLoadout(spec_id, sc.max_lvl);

        local group_info = {};
        for _, g in ipairs(C_Traits.GetGroupDisplayInfoByTreeID(tree_id)) do
            group_info[g.groupID] = g;
        end

        local layout = { trees = {}, by_idx = {} };
        local idx_of_node = {};
        local nodes = {};
        local min_y;
        for tree, list in ipairs(sc.talent_nodes) do
            layout.trees[tree] = { talents = {} };
            for j, node_id in ipairs(list) do
                local node = C_Traits.GetNodeInfo(view_config, node_id);
                if not node then
                    return nil;
                end
                idx_of_node[node_id] = tree*100 + j;
                nodes[tree*100 + j] = node;
                min_y = math.min(min_y or node.posY, node.posY);
            end
        end

        -- nodes sit on a grid of 600, a few are off by 10
        local grid = 600;
        for tree, list in ipairs(sc.talent_nodes) do
            local tree_layout = layout.trees[tree];
            local min_x;
            for j = 1, #list do
                min_x = math.min(min_x or nodes[tree*100 + j].posX, nodes[tree*100 + j].posX);
            end
            for j, node_id in ipairs(list) do
                local idx = tree*100 + j;
                local node = nodes[idx];
                local gate = 0;
                for _, cond_id in ipairs(node.conditionIDs) do
                    local cond = C_Traits.GetConditionInfo(view_config, cond_id);
                    if cond and cond.traitCurrencyID and cond.spentAmountRequired then
                        gate = math.max(gate, cond.spentAmountRequired);
                    end
                end
                for _, group_id in ipairs(node.groupIDs) do
                    local g = group_info[group_id];
                    if g then
                        tree_layout.name = g.displayName;
                        tree_layout.icon = g.icon;
                    end
                end
                local talent = {
                    idx = idx,
                    tree = tree,
                    row = math.floor((node.posY - min_y) / grid + 0.5) + 1,
                    col = math.floor((node.posX - min_x) / grid + 0.5) + 1,
                    max_rank = node.maxRanks,
                    gate = gate,
                    spell = sc.node_id_to_spell_id[node_id],
                    entry_id = node.entryIDs[1],
                    requires_all = {},
                    requires_any = {},
                };
                tree_layout.talents[j] = talent;
                layout.by_idx[idx] = talent;
            end
        end
        for idx, node in pairs(nodes) do
            for _, edge in ipairs(node.visibleEdges) do
                local target = layout.by_idx[idx_of_node[edge.targetNode]];
                if target and edge.type == trait_edge_required then
                    table.insert(target.requires_all, idx);
                elseif target and edge.type == trait_edge_sufficient then
                    table.insert(target.requires_any, idx);
                end
            end
        end
        for _, talent in pairs(layout.by_idx) do
            table.sort(talent.requires_all);
            table.sort(talent.requires_any);
        end
        return layout;
    end;
else
    local function pack(...)
        return { n = select("#", ...), ... };
    end

    build_talent_layout = function()
        local per_tier = PLAYER_TALENTS_PER_TIER or 5;
        local layout = { trees = {}, by_idx = {} };
        local idx_at = {};
        local prereqs = {};
        for tree, order in ipairs(sc.talent_order) do
            local _, name, _, icon = GetTalentTabInfo(tree);
            local tree_layout = { name = name, icon = icon, talents = {} };
            layout.trees[tree] = tree_layout;
            idx_at[tree] = {};
            for j, game_index in ipairs(order) do
                local talent_name, talent_icon, tier, col, _, max_rank = GetTalentInfo(tree, game_index);
                if not tier then
                    return nil;
                end
                local idx = tree*100 + j;
                local rank_spells = sc.talent_ranks[idx];
                local talent = {
                    idx = idx,
                    tree = tree,
                    row = tier,
                    col = col,
                    max_rank = max_rank,
                    gate = (tier - 1) * per_tier,
                    name = talent_name,
                    icon = talent_icon,
                    spell = rank_spells and rank_spells[1],
                    rank_spells = rank_spells,
                    requires_all = {},
                    requires_any = {},
                };
                tree_layout.talents[j] = talent;
                layout.by_idx[idx] = talent;
                idx_at[tree][tier * 10 + col] = idx;
                prereqs[idx] = pack(GetTalentPrereqs(tree, game_index));
            end
        end
        -- prerequisites come as tier, column, learnable, preview learnable per required talent
        for idx, p in pairs(prereqs) do
            local talent = layout.by_idx[idx];
            for k = 1, p.n, 4 do
                local req = p[k] and p[k + 1] and idx_at[talent.tree][p[k] * 10 + p[k + 1]];
                if req then
                    table.insert(talent.requires_all, req);
                end
            end
            table.sort(talent.requires_all);
        end
        return layout;
    end;
end

local talent_layout_built;
local function talent_layout()
    if not talent_layout_built and build_talent_layout then
        talent_layout_built = build_talent_layout();
    end
    return talent_layout_built;
end

local function talent_points_at_lvl(lvl)
    return math.max(0, lvl - 9);
end

local function talent_tree_points(layout, ranks, tree, above_row)
    local pts = 0;
    for _, t in ipairs(layout.trees[tree].talents) do
        if not above_row or t.row < above_row then
            pts = pts + (ranks[t.idx] or 0);
        end
    end
    return pts;
end

local function talent_ranks_total(ranks)
    local pts = 0;
    for _, r in pairs(ranks) do
        pts = pts + r;
    end
    return pts;
end

local function talent_full(layout, ranks, idx)
    return (ranks[idx] or 0) >= layout.by_idx[idx].max_rank;
end

local function talent_prereqs_met(layout, ranks, talent)
    for _, idx in ipairs(talent.requires_all) do
        if not talent_full(layout, ranks, idx) then
            return false;
        end
    end
    if #talent.requires_any == 0 then
        return true;
    end
    for _, idx in ipairs(talent.requires_any) do
        if talent_full(layout, ranks, idx) then
            return true;
        end
    end
    return false;
end

local function talent_unlocked(layout, ranks, talent)
    return talent_tree_points(layout, ranks, talent.tree, talent.row) >= talent.gate and
        talent_prereqs_met(layout, ranks, talent);
end

local function talent_can_add(layout, ranks, idx, points)
    local talent = layout.by_idx[idx];
    return (ranks[idx] or 0) < talent.max_rank and
        (not points or talent_ranks_total(ranks) < points) and
        talent_unlocked(layout, ranks, talent);
end

local function talent_can_remove(layout, ranks, idx)
    local rank = ranks[idx] or 0;
    if rank == 0 then
        return false;
    end
    -- talents a pasted code already breaks do not block
    local tree_talents = layout.trees[layout.by_idx[idx].tree].talents;
    local unlocked_before = {};
    for _, t in ipairs(tree_talents) do
        unlocked_before[t.idx] = talent_unlocked(layout, ranks, t);
    end
    ranks[idx] = rank - 1;
    local ok = true;
    for _, t in ipairs(tree_talents) do
        if t.idx ~= idx and (ranks[t.idx] or 0) > 0 and unlocked_before[t.idx] and
            not talent_unlocked(layout, ranks, t) then
            ok = false;
        end
    end
    ranks[idx] = rank;
    return ok;
end

local function talent_pts(effects, idx)
    return effects.talent_pts[idx] or 0;
end

local function talent_curve_value(effects, idx, curve_id)
    return sc.utils.curve_value(talent_pts(effects, idx), curve_id);
end

local function apply_talents(loadout, effects, wowhead_code, forced, undo)

    local i = 1;
    local tree_index = 1;
    local talent_index = 1;

    while wowhead_code:sub(i, i) ~= "" and wowhead_code:sub(i, i) ~= "_" do
        local next = wowhead_code:sub(i, i);
        local next_num = tonumber(next);
        if next == "-" then
            tree_index = tree_index + 1;
            talent_index = 1;
        elseif next_num then
            local pts = next_num;
            local pts_change;
            if undo then
                pts_change = -pts;
            else
                pts_change = pts;
            end
            local idx = tree_index*100 + talent_index;

            effects.talent_pts[idx] = (effects.talent_pts[idx] or 0) + pts_change;
            if pts > 0 and sc.talent_ranks then
                local effect_id = sc.talent_ranks[idx] and sc.talent_ranks[idx][pts];
                if effect_id then
                    apply_effect(effects,
                                 effect_id,
                                 sc.talent_effects[effect_id],
                                 forced,
                                 1,
                                 undo);
                    -- a castable talent (Seal of Command) procs through its buff
                    if sc.procs[effect_id] and not sc.spells[effect_id] then
                        apply_proc(effects, effect_id, "any", undo);
                    end
                end
            elseif pts > 0 then
                local node_id = sc.talent_nodes[tree_index] and sc.talent_nodes[tree_index][talent_index];
                local effect_id = node_id and sc.node_id_to_spell_id[node_id];
                if effect_id then
                    apply_effect(effects,
                                 effect_id,
                                 sc.talent_effects[effect_id],
                                 forced,
                                 1,
                                 undo,
                                 nil,
                                 nil,
                                 pts);
                    -- a castable talent (Seal of Command) procs through its buff
                    local proc = sc.procs[effect_id];
                    if proc and not sc.spells[effect_id] then
                        apply_proc(effects, effect_id, "any", undo, proc.chance_curve and pts);
                    end
                end
            end

            talent_index = talent_index + 1;
        end
        i = i + 1;
    end


    if __spellcoda_test_all_data__ and not forced then
        -- Testing all special passives
        local passives_applied = 0;
        for id, e in pairs(sc.passives) do
            apply_effect(effects, id, e, true, 1, false, true, true);
            passives_applied = passives_applied + 1;
        end

        print(passives_applied, "gen passives applied");

        -- Testing all talents
        local applied = 0;
        if sc.talent_ranks then
            for k, _  in pairs(sc.talent_ranks) do
                effects.talent_pts[k] = #sc.talent_ranks[k];
            end

            for _, v in pairs(sc.talent_ranks) do
                for _, i in pairs(v) do
                    apply_effect(effects, i, sc.talent_effects[i], true, 1, false, true, true);
                    applied = applied + 1;
                end
            end
        else
            local config_id = C_ClassTalents.GetActiveConfigID();
            for tree, nodes in pairs(sc.talent_nodes) do
                for j, node_id in ipairs(nodes) do
                    local max_rank = C_Traits.GetNodeInfo(config_id, node_id).maxRanks;
                    local spell_id = sc.node_id_to_spell_id[node_id];
                    effects.talent_pts[tree*100 + j] = max_rank;
                    for rank = 1, max_rank do
                        apply_effect(effects, spell_id, sc.talent_effects[spell_id], true, 1, false, true, true, rank);
                        applied = applied + 1;
                    end
                end
            end
        end
        print(applied, "gen talents applied");

    end
end

local GetNumSkillLines = C_SkillInfo and C_SkillInfo.GetNumSkillLines or GetNumSkillLines;

local skill_line_name_rank;
if C_SkillInfo then
    skill_line_name_rank = function(i)
        local info = C_SkillInfo.GetSkillLineInfo(i);
        return info and info.name, info and info.rank;
    end;
else
    skill_line_name_rank = function(i)
        local name, _, _, rank = GetSkillLineInfo(i);
        return name, rank;
    end;
end

local function loadout_talents_info(loadout)

    -- keeps the last read codes, the caller retries while this fails
    if not talents_readable() then
        return false;
    end

    --loadout_front.talents.code = sc.talents.wowhead_talent_code();
    loadout.talents.code = wowhead_talent_code();
    -- no API gives committed ranks while points are staged, so keep the code from the last unstaged read
    if not talents_staged() then
        loadout.talents.committed_code = loadout.talents.code;
    end

    -- weapon skills 
    local success = GetNumSkillLines() ~= 0;
    for i = 1, GetNumSkillLines() do
        local skill_lname, skill = skill_line_name_rank(i);
        local wep_subclass = sc.wpn_skill_lname_to_subclass[skill_lname];
        if wep_subclass then
            loadout.wpn_skills[wep_subclass] = skill;
        end
    end

    -- TODO: never triggers, loadout.talents_code is a typo of loadout.talents.code. Fixing only that would retry
    --       forever, since addon_running_time is compared against an absolute GetTime() based grace time
    if sc.core.addon_running_time < sc.core.login_grace_time and
        loadout.talents_code == "_" and
        UnitLevel("player") >= 10 then
        -- edge case when the talents query won't work shortly after logging in
        success = false;
    end

    return success;
end

---------------------------------------------------------------------------------------------------
talents_export.wowhead_talent_link = wowhead_talent_link
talents_export.wowhead_talent_code_from_url = wowhead_talent_code_from_url;
talents_export.wowhead_talent_code = wowhead_talent_code;
talents_export.talent_code_ranks = talent_code_ranks;
talents_export.talent_code_from_ranks = talent_code_from_ranks;
talents_export.talent_layout = talent_layout;
talents_export.talent_points_at_lvl = talent_points_at_lvl;
talents_export.talent_tree_points = talent_tree_points;
talents_export.talent_ranks_total = talent_ranks_total;
talents_export.talent_unlocked = talent_unlocked;
talents_export.talent_can_add = talent_can_add;
talents_export.talent_can_remove = talent_can_remove;
talents_export.loadout_talents_info = loadout_talents_info;
talents_export.talent_pts = talent_pts;
talents_export.talent_curve_value = talent_curve_value;
talents_export.apply_talents = apply_talents;

sc.talents = talents_export;
