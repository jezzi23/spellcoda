local _, sc = ...;

local aura_idx_effect                  = sc.aura_idx_effect;
local aura_idx_value                   = sc.aura_idx_value;
local special_item_properties          = sc.special_item_properties;

local apply_effect                     = sc.loadouts.apply_effect;
local apply_flat_scaled                = sc.loadouts.apply_flat_scaled;
local apply_proc                       = sc.loadouts.apply_proc;
local apply_procs                      = sc.loadouts.apply_procs;
local write_item_info_from_link        = sc.utils.write_item_info_from_link;
local request_item_data                = sc.utils.request_item_data;
local is_secret                        = sc.utils.is_secret;
local cpy_effects                      = sc.loadouts.cpy_effects;
local client_matches                   = sc.utils.client_matches;
local client_flags                     = sc.client_flags;


---------------------------------------------------------------------------------------------------
local equipment = {};

local slots = {};
for _, v in ipairs({
    "AmmoSlot",
    "HeadSlot",
    "NeckSlot",
    "ShoulderSlot",
    "BackSlot",
    "ChestSlot",
    "ShirtSlot",
    "TabardSlot",
    "WristSlot",
    "HandsSlot",
    "WaistSlot",
    "LegsSlot",
    "FeetSlot",
    "Finger0Slot",
    "Finger1Slot",
    "Trinket0Slot",
    "Trinket1Slot",
    "MainHandSlot",
    "SecondaryHandSlot",
    "RangedSlot",
    "Bag0Slot",
    "Bag1Slot",
    "Bag2Slot",
    "Bag3Slot"
}) do
    slots[v] = GetInventorySlotInfo(v);
end

local one_hand_slots;
if sc.dual_wield_class then
    one_hand_slots = { slots.MainHandSlot, slots.SecondaryHandSlot };
else
    one_hand_slots = { slots.MainHandSlot };
end

local inv_type_to_slot_ids = {
    INVTYPE_AMMO = { slots.AmmoSlot },
    INVTYPE_HEAD = { slots.HeadSlot },
    INVTYPE_NECK = { slots.NeckSlot },
    INVTYPE_SHOULDER = { slots.ShoulderSlot },
    INVTYPE_BODY = { slots.ShirtSlot },
    INVTYPE_CHEST = { slots.ChestSlot },
    INVTYPE_ROBE = { slots.ChestSlot },
    INVTYPE_WAIST = { slots.WaistSlot },
    INVTYPE_LEGS = { slots.LegsSlot },
    INVTYPE_FEET = { slots.FeetSlot },
    INVTYPE_WRIST = { slots.WristSlot },
    INVTYPE_HAND = { slots.HandsSlot },
    INVTYPE_FINGER = { slots.Finger0Slot, slots.Finger1Slot },
    INVTYPE_TRINKET = { slots.Trinket0Slot, slots.Trinket1Slot },
    INVTYPE_CLOAK = { slots.BackSlot },
    INVTYPE_WEAPON = one_hand_slots,
    INVTYPE_2HWEAPON = { slots.MainHandSlot },
    INVTYPE_WEAPONMAINHAND = { slots.MainHandSlot },
    INVTYPE_WEAPONOFFHAND = { slots.SecondaryHandSlot },
    INVTYPE_SHIELD = { slots.SecondaryHandSlot },
    INVTYPE_HOLDABLE = { slots.SecondaryHandSlot },
    INVTYPE_TABARD = { slots.TabardSlot },
    INVTYPE_RANGED = { slots.RangedSlot },
    INVTYPE_RANGEDRIGHT = { slots.RangedSlot },
    INVTYPE_RELIC = { slots.RangedSlot },
    INVTYPE_THROWN = { slots.RangedSlot },
};

local inv_type_to_rand_prop_points_index = {
    INVTYPE_HEAD           = 1,
    INVTYPE_CHEST          = 1,
    INVTYPE_ROBE           = 1,
    INVTYPE_LEGS           = 1,
    INVTYPE_2HWEAPON       = 1,
    INVTYPE_SHOULDER       = 2,
    INVTYPE_WAIST          = 2,
    INVTYPE_FEET           = 2,
    INVTYPE_HAND           = 2,
    INVTYPE_TRINKET        = 2,
    INVTYPE_NECK           = 3,
    INVTYPE_WRIST          = 3,
    INVTYPE_FINGER         = 3,
    INVTYPE_CLOAK          = 3,
    INVTYPE_HOLDABLE       = 3,
    INVTYPE_SHIELD         = 3,
    INVTYPE_WEAPON         = 4,
    INVTYPE_WEAPONMAINHAND = 4,
    INVTYPE_WEAPONOFFHAND  = 4,
    INVTYPE_RANGED         = 5,
    INVTYPE_RANGEDRIGHT    = 5,
    INVTYPE_RELIC          = 5,
    INVTYPE_THROWN         = 5,
}


local wpn_strs = {
    [slots.MainHandSlot] = "mh",
    [slots.SecondaryHandSlot] = "oh",
    [slots.RangedSlot] = "ranged"
};

local function add_item_set_piece(effects, item_id, undo)

    local num_set_pieces = effects.num_set_pieces;
    local set_id = sc.set_items[item_id];
    if set_id then
        num_set_pieces[set_id] = num_set_pieces[set_id] or 0;
        if undo then
            num_set_pieces[set_id] = num_set_pieces[set_id] - 1;
        else
            num_set_pieces[set_id] = num_set_pieces[set_id] + 1;
        end
    end
end

local function num_set_pieces(effects, set_id)
    if effects.num_set_pieces[set_id] then
        return effects.num_set_pieces[set_id];
    else
        return 0;
    end
end

local function has_enchant(effects, enchant_id)
    local ench = effects.enchants[enchant_id];
    return ench and ench ~= 0;
end

local GetItemStats = GetItemStats or C_Item.GetItemStats;

local function apply_item_stats(effects, link, forced, undo)
    local stats = link and GetItemStats(link);
    if not stats then
        return;
    end
    for k, v in pairs(stats) do
        local auras = sc.item_stat_effects[k];
        if auras then
            if undo then
                v = -v;
            end
            apply_flat_scaled(effects, auras, v, forced);
        end
    end
end

local function item_dps(item_info)
    local stats = item_info.link and GetItemStats(item_info.link);
    return stats and stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT;
end

-- the tooltip's damage line is built from these global strings, so each locale is read in its own wording
local damage_templates;
local school_by_lname;

-- order holds the argument index of each capture, positional placeholders (%2$s) can reorder them
local function damage_pattern(template)
    local order = {};
    local marked = string.gsub(template, "%%(%d*)%$?s", function(idx)
        order[#order + 1] = tonumber(idx) or (#order + 1);
        return "\001";
    end);
    marked = string.gsub(marked, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0");
    marked = string.gsub(marked, "\001", "(.-)");
    return "^"..marked.."$", order;
end

local function init_damage_templates()
    damage_templates = {};
    for _, t in ipairs({
        { "DAMAGE_TEMPLATE_WITH_SCHOOL", true },
        { "DAMAGE_TEMPLATE", true },
        { "SINGLE_DAMAGE_TEMPLATE_WITH_SCHOOL", false },
        { "SINGLE_DAMAGE_TEMPLATE", false },
    }) do
        local template = _G[t[1]];
        -- grammar escapes (|3 in ruRU) are expanded in the rendered text and never match
        if type(template) == "string" and not string.find(template, "|", 1, true) then
            local pattern, order = damage_pattern(template);
            damage_templates[#damage_templates + 1] = { pattern = pattern, order = order, range = t[2] };
        end
    end
    school_by_lname = {};
    for school, key in pairs({ [2] = "HOLY", [3] = "FIRE", [4] = "NATURE", [5] = "FROST", [6] = "SHADOW", [7] = "ARCANE" }) do
        for _, global in ipairs({ "DAMAGE_SCHOOL"..school, "STRING_SCHOOL_"..key }) do
            local lname = _G[global];
            if type(lname) == "string" then
                school_by_lname[string.lower(lname)] = school;
            end
        end
    end
end

-- min, max, school or nil
local function parse_damage_line(text)
    for _, t in ipairs(damage_templates) do
        local captures = { string.match(text, t.pattern) };
        if captures[1] then
            local args = {};
            for i, v in ipairs(captures) do
                args[t.order[i]] = v;
            end
            local min, max, school_lname = tonumber(args[1]), nil, nil;
            if t.range then
                max, school_lname = tonumber(args[2]), args[3];
            else
                max, school_lname = min, args[2];
            end
            if min and max then
                return min, max, school_lname and school_by_lname[string.lower(school_lname)] or 1;
            end
        end
    end
    -- unknown wording, physical assumed
    local min, max = text:match("(%d+)%s*%-%s*(%d+)");
    if min then
        return tonumber(min), tonumber(max), 1;
    end
end

local function weapon_from_tooltip(link)
    local data = link and C_TooltipInfo and C_TooltipInfo.GetHyperlink(link);
    if not data or not data.lines then
        return;
    end
    if not damage_templates then
        init_damage_templates();
    end
    for _, line in ipairs(data.lines) do
        local left, right = line.leftText, line.rightText;
        if is_secret(left) or is_secret(right) then
            return;
        end
        if left and right then
            local int, frac = right:match("(%d+)[.,](%d+)");
            if int then
                local min, max, school = parse_damage_line(left);
                if min then
                    local delay = tonumber(int.."."..frac);
                    if delay > 0 then
                        return min, max, delay, school;
                    end
                    return;
                end
            end
        end
    end
end

local shield_block_pattern;

local function shield_block_from_tooltip(link)
    local data = link and C_TooltipInfo and C_TooltipInfo.GetHyperlink(link);
    if not data or not data.lines then
        return;
    end
    if not shield_block_pattern then
        local template = SHIELD_BLOCK_TEMPLATE;
        if type(template) ~= "string" or string.find(template, "|", 1, true) then
            return;
        end
        local escaped = template:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1");
        shield_block_pattern = "^"..escaped:gsub("%%%%[sd]", "(%%d+)").."$";
    end
    for _, line in ipairs(data.lines) do
        local left = line.leftText;
        if is_secret(left) then
            return;
        end
        local block = left and left:match(shield_block_pattern);
        if block then
            return tonumber(block);
        end
    end
end

-- the shield's own block value
local function shield_block(item_info)
    local block = sc.shield_block[item_info.id];
    if block then
        return block;
    end
    local by_quality = item_info.ilvl and sc.shield_block_by_ilvl[item_info.ilvl];
    block = by_quality and item_info.quality and by_quality[item_info.quality];
    if block then
        return block;
    end
    return shield_block_from_tooltip(item_info.link) or 0;
end

local function weapon_min_max(avg, variance)
    local lo, hi = 1 - 0.5 * variance, 1 + 0.5 * variance;
    local sum = math.floor(2 * avg + 0.5);
    local base = math.floor(avg * lo);
    for min = base - 1, base + 1 do
        local max = sum - min;
        if math.max(min / lo, (max - 0.5) / hi) < math.min((min + 1) / lo, (max + 0.5) / hi) then
            return min, max;
        end
    end
    return base, sum - base;
end

-- min, max, delay, school or nil
local weapon_stats;
if sc.weapons then
    weapon_stats = function(item_info)
        local wpn = sc.weapons[item_info.id];
        if not wpn then
            return weapon_from_tooltip(item_info.link);
        end
        return wpn[1], wpn[2], wpn[3], wpn[4];
    end;
else
    weapon_stats = function(item_info)
        local wpn = sc.scaled_weapons[item_info.id];
        if not wpn then
            return weapon_from_tooltip(item_info.link);
        end
        local dps = item_dps(item_info);
        if dps then
            local min, max = weapon_min_max(dps * wpn[1], wpn[2]);
            return min, max, wpn[1], wpn[3];
        end
    end;
end

-- the tooltip's "adds x damage per second" or nil
local ammo_dps;
if sc.weapons then
    ammo_dps = function(item_info)
        local ammo = sc.weapons[item_info.id];
        return ammo and 0.5 * (ammo[1] + ammo[2]);
    end;
else
    ammo_dps = function(item_info)
        local ammo = sc.scaled_weapons[item_info.id];
        local dps = ammo and item_dps(item_info);
        return dps and dps * ammo[1];
    end;
end

local function apply_weapon(effects, item_info, slot, undo)

    local mod;
    if undo then
        mod = -1;
    else
        mod = 1;
    end


    --if not subclass_id then
    --    if wpn_effect then
    --        -- defaults to Fist weapon subclass which Unarmed skill line picks up on
    --        subclass_id = 13;
    --    else
    --        -- empty slot
    --        subclass_id = 0;
    --    end
    --end
    local subclass_id = item_info.subclass_id or 13;
    effects.raw["wpn_subclass_"..wpn_strs[slot]] = effects.raw["wpn_subclass_"..wpn_strs[slot]] + mod*subclass_id;

    if not item_info.id then
        return;
    end

    local min, max, delay, school = weapon_stats(item_info);
    if not min then
        return;
    end

    effects.raw["wpn_min_"..wpn_strs[slot]] = effects.raw["wpn_min_"..wpn_strs[slot]] + mod*min;
    effects.raw["wpn_max_"..wpn_strs[slot]] = effects.raw["wpn_max_"..wpn_strs[slot]] + mod*max;
    effects.raw["wpn_delay_"..wpn_strs[slot]] = effects.raw["wpn_delay_"..wpn_strs[slot]] + mod*delay;
    if slot == slots.RangedSlot then
        effects.raw["wpn_school_"..wpn_strs[slot]] = effects.raw["wpn_school_"..wpn_strs[slot]] + mod*school;
    end
end

local function apply_damage_enchant(effects, dmg_effect, slot, undo)
    local mod;
    if undo then
        mod = -1;
    else
        mod = 1;
    end
    effects.raw["wpn_min_"..wpn_strs[slot]] = effects.raw["wpn_min_"..wpn_strs[slot]] + mod*dmg_effect[1];
    effects.raw["wpn_max_"..wpn_strs[slot]] = effects.raw["wpn_max_"..wpn_strs[slot]] + mod*dmg_effect[2];
end

local function apply_ammo(effects, item_info, undo)
    local dps = ammo_dps(item_info);
    if not dps then
        return;
    end
    if undo then
        dps = -dps;
    end
    effects.raw.ammo_dps = effects.raw.ammo_dps + dps;
end

local function apply_armor(effects, item_info, undo)
    local armor = sc.armor and sc.armor[item_info.id];
    if not armor then
        return;
    end
    local mod
    if undo then
        mod = -1;
    else
        mod = 1;
    end
    effects.raw.base_res_phys_flat = effects.raw.base_res_phys_flat + mod*armor;
end

local gems_buffer = {};

-- while apply_items_cmp runs: net count per enchant, gem and set bonus id, a category changed when one of its counts
-- is not 0; categories the comparison does not apply are counted without applying them (cmp_count_only)
local cmp_tally;
local cmp_tally_buffer = { enchant = {}, gems = {}, set_bonuses = {} };
local cmp_count_only = false;
-- bits of apply_items_cmp's returns
local cmp_changes = { enchant = 1, gems = 2, set_bonuses = 4 };

local function tally(category, key, undo)
    if cmp_tally then
        local counts = cmp_tally[category];
        counts[key] = (counts[key] or 0) + ((undo and -1) or 1);
    end
end

local function tally_changed_and_clear(counts)
    local changed = false;
    for k, v in pairs(counts) do
        if v ~= 0 then
            changed = true;
        end
        counts[k] = nil;
    end
    return changed;
end

local function tally_enchant(enchant_id, slot, undo)
    if enchant_id and (sc.enchants[enchant_id] or
        (slot and (sc.enchant_procs[enchant_id] or (wpn_strs[slot] and sc.damage_enchants[enchant_id])))) then
        tally("enchant", enchant_id, undo);
    end
end

local function apply_enchant(effects, enchant_id, forced, undo, slot)
    if not enchant_id then
        return;
    end

    tally_enchant(enchant_id, slot, undo);

    effects.enchants[enchant_id] = effects.enchants[enchant_id] or 0;
    if undo then
        effects.enchants[enchant_id] = effects.enchants[enchant_id] - 1;
    else
        effects.enchants[enchant_id] = effects.enchants[enchant_id] + 1;
    end

    -- check for special +Damage enchant towards weapon slot which are not treated as aura effects
    if slot and wpn_strs[slot] and sc.damage_enchants[enchant_id] then
        apply_damage_enchant(effects, sc.damage_enchants[enchant_id], slot, undo);
    end
    if slot then
        apply_procs(effects, sc.enchant_procs[enchant_id], wpn_strs[slot] or "any", undo);
    end

    if sc.enchants[enchant_id] then
        for _, effect_id in pairs(sc.enchants[enchant_id]) do
            apply_effect(effects, effect_id, sc.enchant_effects[effect_id], forced, 1.0, undo, false);
        end
    end
end

local function apply_gems(effects, forced, undo, item_id, gem1, gem2, gem3, gem4)

    local item_sockets = sc.item_sockets[item_id];
    if not item_sockets then
        return;
    end

    gems_buffer[1] = gem1;
    gems_buffer[2] = gem2;
    gems_buffer[3] = gem3;
    gems_buffer[4] = gem4;

    local socket_bonus_matched = true;

    for i = 1, 4 do
        local socket = item_sockets[i+1]; -- first index reserved for bonus id
        if not socket then
            break;
        end
        if not gems_buffer[i] then
            socket_bonus_matched = false;
        end

        local gem_item_id = gems_buffer[i];
        local gem_id = gem_item_id and sc.gem_items[gem_item_id];
        local gem = gem_id and sc.gems[gem_id];
        local ench = gem and sc.enchants[gem[1]];

        local gem_type = (gem and gem[2]) or 0;
        if bit.band(item_sockets[i+1], gem_type) == 0 then
            -- gem and socket color mismatch
            socket_bonus_matched = false;
        end
        if ench then
            tally("gems", gem[1], undo);
        end
        if ench and not cmp_count_only then
            for _, effect_id in pairs(ench) do
                apply_effect(effects, effect_id, sc.enchant_effects[effect_id], forced, 1.0, undo, false);
            end
        end
    end

    if socket_bonus_matched then
        local ench = sc.enchants[item_sockets[1]];
        if ench then
            tally("gems", item_sockets[1], undo);
        end
        if ench and not cmp_count_only then
            for _, effect_id in pairs(ench) do
                apply_effect(effects, effect_id, sc.enchant_effects[effect_id], forced, 1.0, undo, false);
            end
        end
    end
end

-- skill of the attack in druid forms, which use the feral skill instead of the weapon's
local function feral_skill(loadout)
    local skill = loadout.wpn_skills[sc.feral_skill_as_wpn_subclass_hack];
    -- feral skill as weapon skill only works in vanilla
    -- I think we did this hack because some things could increase
    -- the feral skill i.e. weapon skill for some druid forms
    -- The following is needed to fix TBC
    -- forever reports the real skill, rank 1 is a genuine value there
    if skill == 1 and not client_matches(client_flags.forever) then
        skill = loadout.lvl*5;
    end
    return skill;
end

local function wpn_skill_for_slot(loadout, effects, slot, weapon_subclass_id)

    local wpn_skill = 0;

    if not wpn_strs[slot] then
        return wpn_skill;
    end

    local base_skill;
    if slot == slots.MainHandSlot and loadout.shapeshift_feral_skill ~= 0 then
        weapon_subclass_id = sc.feral_skill_as_wpn_subclass_hack;
        base_skill = feral_skill(loadout);
    elseif weapon_subclass_id then
        base_skill = loadout.wpn_skills[weapon_subclass_id];
    end

    if base_skill then
        wpn_skill = base_skill;
        for mask, v in pairs(effects.wpn_subclass.skill_flat) do
            if bit.band(mask, bit.lshift(1, weapon_subclass_id)) ~= 0 then
                wpn_skill = wpn_skill + v;
            end
        end
    end
    return wpn_skill;
end

local function apply_item_cmp(effects, item_info, slot, undo, should_apply_gems, should_apply_enchant, shapeshift)

    item_info.wpn_skill = 0;

    if wpn_strs[slot] then
        -- need to be able to reset unarmed subclass here even if no item id
        apply_weapon(effects, item_info, slot, undo);
    end

    if not item_info.id then
        return;
    end

    if item_info.class_id == 4 and item_info.subclass_id == 6 then
        -- shields
        if undo then
            effects.raw.can_block = effects.raw.can_block - 1;
            effects.raw.block_value_flat = effects.raw.block_value_flat - shield_block(item_info);
        else
            effects.raw.can_block = effects.raw.can_block + 1;
            effects.raw.block_value_flat = effects.raw.block_value_flat + shield_block(item_info);
        end
    end

    if sc.items[item_info.id] then
        for _, id in pairs(sc.items[item_info.id]) do
            if sc.item_effects[id] then
                apply_effect(
                    effects,
                    id,
                    sc.item_effects[id],
                    true,
                    1,
                    undo,
                    false,
                    shapeshift
                );
            end
        end
    end

    apply_procs(effects, sc.item_procs[item_info.id], wpn_strs[slot] or "any", undo);

    apply_item_stats(effects, item_info.link, true, undo);

    if should_apply_gems then
        apply_gems(effects, true, undo, item_info.id,
                   item_info.gem1, item_info.gem2, item_info.gem3, item_info.gem4);
    end
    if should_apply_enchant and item_info.enchant_id then
        apply_enchant(effects, item_info.enchant_id, true, undo, slot);
    end

    if item_info.suffix_id and sc.suffix_ids[item_info.suffix_id] then
        for ench_idx, ench_id in pairs(sc.suffix_ids[item_info.suffix_id]) do
            if sc.enchants[ench_id] then
                for _, effect_id in pairs(sc.enchants[ench_id]) do

                    local enchant_effects = sc.enchant_effects[effect_id];

                    -- suffix auras always have only 1 entry if any

                    if item_info.suffix_id < 0 and #enchant_effects > 0 then

                        -- suffixes with negative ID behave differently and scale with ilvl depending on
                        -- item type, ilvl and quality

                        -- various checks needed which could theoretically fail out in the wild
                        local value = (
                            item_info.inv_type and
                            item_info.ilvl and
                            item_info.quality and
                            sc.ilvl_to_quality_rand_prop_points[item_info.ilvl] and
                            sc.ilvl_to_quality_rand_prop_points[item_info.ilvl][item_info.quality] and
                            inv_type_to_rand_prop_points_index[item_info.inv_type] and
                                math.floor(
                                    sc.ilvl_to_quality_rand_prop_points[item_info.ilvl][math.max(2, math.min(4, item_info.quality))][
                                        inv_type_to_rand_prop_points_index[item_info.inv_type]
                                    ]
                                    *
                                    sc.random_suffix_allocation_pct[item_info.suffix_id][ench_idx]
                                )
                        ) or 0;

                        local prev_values = {};
                        for i, aura in ipairs(enchant_effects) do
                            if aura[aura_idx_effect] ~= "stat_flat" then
                                -- flat stats gets populated in GetItems, deal with others
                                prev_values[i] = aura[aura_idx_value];
                                aura[aura_idx_value] = value;
                            end
                        end
                        apply_effect(effects, effect_id, enchant_effects, true, 1, undo, false);
                        for i, prev in pairs(prev_values) do
                            enchant_effects[i][aura_idx_value] = prev;
                        end

                    else
                        apply_effect(effects, effect_id, enchant_effects, true, 1, undo, false);
                    end


                end
            end
        end
    end
    apply_armor(effects, item_info, undo);

    if slot == slots.AmmoSlot then
        apply_ammo(effects, item_info, undo);
    end
end

local function apply_set_bonuses(effects, force, undo, shapeshift)

    for set_id, num in pairs(effects.num_set_pieces) do
        if num > 1 then
            local procs = sc.set_procs[set_id];
            if procs then
                for _, v in pairs(procs) do
                    if num >= v[1] then
                        -- negative, apart from the set effect ids
                        tally("set_bonuses", -v[2], undo);
                        if not cmp_count_only then
                            apply_proc(effects, v[2], "any", undo);
                        end
                    end
                end
            end
            for _, v in ipairs(sc.scripts.set_bonuses[set_id] or {}) do
                if num >= v[1] then
                    tally("set_bonuses", v[2], undo);
                end
            end
            local bonuses = sc.set_bonuses[set_id];
            if bonuses then -- remove this check when old sets handling is gone
                for _, v in pairs(bonuses) do
                    local threshold = v[1];
                    local effect_id = v[2];
                    if num < threshold then
                        break;
                    end

                    if sc.set_effects[effect_id] then
                        tally("set_bonuses", effect_id, undo);
                    end

                    if not cmp_count_only then
                        apply_effect(
                            effects,
                            effect_id,
                            sc.set_effects[effect_id],
                            force,
                            1.0,
                            undo,
                            nil,
                            shapeshift
                        );
                    end
                end
            end
        end
    end
end

-- swaps the set pieces of the old items for the new ones, revert swaps back
local function swap_set_pieces(effects, new_items, old_items, revert)
    for slot, new_info in pairs(new_items) do
        local old_info = old_items[slot];
        if old_info and old_info.id then
            add_item_set_piece(effects, old_info.id, not revert);
        end
        if new_info.id then
            add_item_set_piece(effects, new_info.id, revert);
        end
    end
end

-- returns two masks of cmp_changes: the known enchant, gem and set bonus effects that changed (gained or lost) and are
-- applied, and those that changed but are not applied
local function apply_items_cmp(loadout, effects, new_items, old_items,
                               should_apply_gems, should_apply_enchant, should_apply_set_bonuses)

    cmp_tally = cmp_tally_buffer;

    local shapeshift = sc.class == sc.classes.druid and sc.utils.class_misc_count(effects, 0) ~= 0;

    for slot, new_info in pairs(new_items) do

        local old_info = old_items[slot];

        --if old_info and old_info.id then
        if old_info then
            -- Force undo on old item
            apply_item_cmp(effects, old_info, slot, true, should_apply_gems, should_apply_enchant, shapeshift)
        end
        -- Force apply new item
        --if new_info.id then
        --    apply_item_cmp(effects, new_info, slot, false, should_apply_gems, should_apply_enchant, shapeshift)
        --end
        apply_item_cmp(effects, new_info, slot, false, should_apply_gems, should_apply_enchant, shapeshift)
    end

    if should_apply_set_bonuses then

        -- force undo active
        apply_set_bonuses(effects, true, true, shapeshift);
        swap_set_pieces(effects, new_items, old_items, false);
        -- force apply with changes
        apply_set_bonuses(effects, true, false, shapeshift);
    end

    cmp_count_only = true;
    if not should_apply_gems or not should_apply_enchant then
        for slot, new_info in pairs(new_items) do
            local old_info = old_items[slot];
            if not should_apply_enchant then
                if old_info and old_info.id then
                    tally_enchant(old_info.enchant_id, slot, true);
                end
                if new_info.id then
                    tally_enchant(new_info.enchant_id, slot, false);
                end
            end
            if not should_apply_gems then
                if old_info and old_info.id then
                    apply_gems(effects, true, true, old_info.id,
                               old_info.gem1, old_info.gem2, old_info.gem3, old_info.gem4);
                end
                if new_info.id then
                    apply_gems(effects, true, false, new_info.id,
                               new_info.gem1, new_info.gem2, new_info.gem3, new_info.gem4);
                end
            end
        end
    end
    if not should_apply_set_bonuses then
        apply_set_bonuses(effects, true, true, shapeshift);
        swap_set_pieces(effects, new_items, old_items, false);
        apply_set_bonuses(effects, true, false, shapeshift);
        swap_set_pieces(effects, new_items, old_items, true);
    end
    cmp_count_only = false;
    cmp_tally = nil;

    local applied = 0;
    if should_apply_enchant then
        applied = applied + cmp_changes.enchant;
    end
    if should_apply_gems then
        applied = applied + cmp_changes.gems;
    end
    if should_apply_set_bonuses then
        applied = applied + cmp_changes.set_bonuses;
    end
    local changed = 0;
    for category, flag in pairs(cmp_changes) do
        if tally_changed_and_clear(cmp_tally_buffer[category]) then
            changed = changed + flag;
        end
    end
    return bit.band(changed, applied), bit.band(changed, bit.bnot(applied));
end

local equipped_wpn_info = {};
local equipped_ammo_info = {};

-- stats and weapon damage of an item that was not cached at the scan are missing until it is scanned again
local function equipped_item_data_received()
    sc.core.equipment_update_needed = true;
    sc.loadouts.force_update = true;
end

local function apply_equipment(loadout, effects)

    for _, slot in pairs(slots) do
        loadout.items[slot] = GetInventoryItemID("player", slot);
        loadout.item_links[slot] = GetInventoryItemLink("player", slot);
    end

    for _, id in pairs(loadout.items) do
        add_item_set_piece(effects, id, false);
    end

    local found_anything = false;

    apply_set_bonuses(effects, false, false);

    -- NOTE: Enchant changes might not force an equipment update
    -- enchants are tracked here because im some edge cases they may be hard referenced by id

    -- NOTE: shortly after logging in, the equipment querying API won't work
    --       (but does for /reload). Track if we get nothing so we can signal
    --       that equipment scanning needs to be done again on next update

    for _, item in pairs(slots) do
        local item_link = loadout.item_links[item];
        local id = loadout.items[item];
        if item_link then
            if id then
                request_item_data(id, equipped_item_data_received);
            end
            if id and sc.items[id] then
                for _, effect_id in pairs(sc.items[id]) do
                    apply_effect(effects, effect_id, sc.item_effects[effect_id], false, 1.0);
                end
            end
            if id then
                apply_procs(effects, sc.item_procs[id], wpn_strs[item] or "any", false);
            end
            apply_item_stats(effects, item_link, false, false);
            found_anything = true;
            local _, enchant_id, gem1, gem2, gem3, gem4, suffix_id =
                strsplit(":", item_link:match("|Hitem:(.+)|h"));

            enchant_id = tonumber(enchant_id);
            apply_enchant(effects, enchant_id, false, false, item);

            apply_gems(effects, false, false, id,
                       tonumber(gem1), tonumber(gem2), tonumber(gem3), tonumber(gem4));

            suffix_id = tonumber(suffix_id);
            if suffix_id and sc.suffix_ids[suffix_id] then
                for _, ench_id in pairs(sc.suffix_ids[suffix_id]) do
                    apply_enchant(effects, ench_id, false, false, item);
                end
            end
        end
        if wpn_strs[item] then
            write_item_info_from_link(equipped_wpn_info, item_link);
            equipped_wpn_info.id = id;
            if item_link and not equipped_wpn_info.subclass_id then
                found_anything = false;
            end

            apply_weapon(effects, equipped_wpn_info, item, false);
        end
    end
    if write_item_info_from_link(equipped_ammo_info, loadout.item_links[slots.AmmoSlot]) then
        apply_ammo(effects, equipped_ammo_info, false);
    end
    local offhand_link = loadout.item_links[slots.SecondaryHandSlot];
    if offhand_link then
        local _, _, _, _, _, class_id, subclass_id = C_Item.GetItemInfoInstant(offhand_link);
        if class_id == 4 and subclass_id == 6 then
            -- shield
            effects.raw.can_block = effects.raw.can_block + 1;
        end
    end

    local enchant_id = loadout.temp_enchant_mh;
    if sc.enchants[enchant_id] then
         -- may need to deal with weapon slots here instead of nil
        local slot = nil;
        apply_enchant(effects, enchant_id, false, false, slot);
    end
    apply_procs(effects, sc.enchant_procs[loadout.temp_enchant_mh], "mh", false);
    apply_procs(effects, sc.enchant_procs[loadout.temp_enchant_oh], "oh", false);

    if bit.band(sc.game_mode, sc.game_modes.season_of_discovery) ~= 0 then
        for _, i in pairs(slots) do
            local rune_slot = C_Engraving.GetRuneForEquipmentSlot(i);
            if rune_slot then
                local ench_id = rune_slot.itemEnchantmentID;
                if ench_id then
                    apply_enchant(effects, ench_id, false, false, nil);
                    apply_procs(effects, sc.enchant_procs[ench_id], "any", false);
                end
            end
        end
    end

    if __spellcoda_test_all_data__ then

        -- Testing all items
        local items_applied = 0;
        for _, v in pairs(sc.items) do
            for _, id in pairs(v) do
                apply_effect(effects, id, sc.item_effects[id], true, 1.0, false, true, true);
                items_applied = items_applied + 1;
            end
        end
        print(items_applied, "gen items applied");
        local sets_applied = 0;
        for k, v in pairs(sc.set_bonuses) do
            for _, bonus in pairs(v) do
                local id = bonus[2];

                apply_effect(effects, id, sc.set_effects[id], true, 1.0, false, true, true);
                sets_applied = sets_applied + 1;
            end
            effects.num_set_pieces[k] = 10;
        end
        print(sets_applied, "gen sets applied");

        local enchants_applied = 0;
        for k, v in pairs(sc.enchants) do
            for _, id in pairs(v) do

                effects.enchants[k] = 1;
                apply_effect(effects, id, sc.enchant_effects[id], true, 1.0, false, true, true);
                enchants_applied = enchants_applied + 1;
            end
        end
        print(enchants_applied, "gen enchants applied");

        for _, script in ipairs(sc.scripts.all) do
            if script.equip and (effects.scripted.equip[script.id] or 0) == 0 then
                print("SpellCoda: no item or enchant has script", script.id);
            end
        end
        for set_id in pairs(sc.scripts.set_bonuses) do
            effects.num_set_pieces[set_id] = 10;
        end
        for _, id in ipairs(sc.scripts.unknown_talents) do
            print("SpellCoda: no talent has script", id);
        end

        local procs_applied = 0;
        for id in pairs(sc.procs) do
            effects.procs.any[id] = 1;
            procs_applied = procs_applied + 1;
        end
        print(procs_applied, "gen procs applied");
    end

    return found_anything;
end

---------------------------------------------------------------------------------------------------
equipment.num_set_pieces                = num_set_pieces;
equipment.apply_enchant                 = apply_enchant;
equipment.has_enchant                   = has_enchant;
equipment.apply_equipment               = apply_equipment;
equipment.apply_items_cmp               = apply_items_cmp;
equipment.cmp_changes                   = cmp_changes;
equipment.wpn_skill_for_slot            = wpn_skill_for_slot;
equipment.weapon_stats                  = weapon_stats;
equipment.ammo_dps                      = ammo_dps;
equipment.feral_skill                   = feral_skill;
equipment.slots                         = slots;
equipment.inv_type_to_slot_ids          = inv_type_to_slot_ids;

sc.equipment = equipment;
