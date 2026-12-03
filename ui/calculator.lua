local _, sc = ...;

local L                               = sc.L;
local clear_table                     = sc.utils.clear_table;
local client_matches                  = sc.utils.client_matches;
local is_secret                       = sc.utils.is_secret;
local client_flags                    = sc.client_flags;
local write_item_info_from_link       = sc.utils.write_item_info_from_link;
local request_item_data               = sc.utils.request_item_data;
local wowhead_talent_link             = sc.talents.wowhead_talent_link;
local wowhead_talent_code_from_url    = sc.talents.wowhead_talent_code_from_url;
local inv_type_to_slot_ids            = sc.equipment.inv_type_to_slot_ids;
local apply_items_cmp                 = sc.equipment.apply_items_cmp;
local slots                           = sc.equipment.slots;
local update_loadout_and_effects      = sc.loadouts.update_loadout_and_effects;
local active_loadout                  = sc.loadouts.active_loadout
local stats_diff_format               = sc.loadouts.stats_diff_format;
local stats_format                    = sc.loadouts.stats_format;
local stats_sheet                     = sc.loadouts.stats_sheet;
local sheet_text                      = sc.stat_lines.sheet_text;
local cpy_effects                     = sc.loadouts.cpy_effects;
local effects_finalize_forced         = sc.loadouts.effects_finalize_forced;
local empty_effects                   = sc.loadouts.empty_effects;
local buff_category                   = sc.buffs.buff_category;
local buffs                           = sc.buffs.buffs;
local target_buffs                    = sc.buffs.target_buffs;
local item_cmp_included_changes_str   = sc.tooltip.item_cmp_included_changes_str;
local plan_spells_text                = sc.tooltip.plan_spells_text;
local write_plan_spells_tooltip       = sc.tooltip.write_plan_spells_tooltip;
local config                          = sc.config;

local ui = sc.ui;
local buff_categories_colors    = ui.buff_categories_colors;
local confirm                   = ui.confirm;
local create_subtabs            = ui.create_subtabs;
local create_talent_picker      = ui.create_talent_picker;
local dump_text                 = ui.dump_text;
local editbox_config            = ui.editbox_config;
local font                      = ui.font;
local bottom_button_space       = ui.bottom_button_space;
local bottom_right_button       = ui.bottom_right_button;
local small_button              = ui.small_button;
local libDD                     = ui.libDD;
local make_divider              = ui.make_divider;
local open_compared_spells_list = ui.open_compared_spells_list;
local open_stat_lines           = ui.open_stat_lines;


local default_talents_plan = {
    use_custom = false,
    custom_code = "_",
};
local default_buffs_plan = {
    use_custom = false,
    preserve_active = true,
    player_buffs = {},
    target_buffs = {},
};

local working_item_plan = {};
local working_stats = sc.loadouts.manual_effects_zero_diff();
local working_talents = sc.utils.deep_table_copy(default_talents_plan);
local working_buffs = sc.utils.deep_table_copy(default_buffs_plan);
local forced_buffs_lname_to_id = {};
local working_name = "";

-- plans saved before the split hold one value for both under "pen"
local function saved_stat_text(plan, stats_key)
    return plan.stats[stats_key] or
        ((stats_key == "armor_pen" or stats_key == "spell_pen") and plan.stats.pen) or "";
end

-- keys missing from the saved plan count as their defaults, as when loading it
local function plan_matches(plan)
    for slot, info in pairs(working_item_plan) do
        local saved = plan.items[slot];
        if not saved or saved.link ~= info.link or saved.enchant_id ~= info.enchant_id then
            return false;
        end
    end
    for slot in pairs(plan.items) do
        if not working_item_plan[slot] then
            return false;
        end
    end
    for stats_key, v in pairs(__sc_frame.calculator_frame.stats.stat_fields) do
        if v.editbox:GetText() ~= saved_stat_text(plan, stats_key) then
            return false;
        end
    end
    for k, v in pairs(default_talents_plan) do
        if working_talents[k] ~= (plan.talents[k] or v) then
            return false;
        end
    end
    for k, v in pairs(default_buffs_plan) do
        local saved = plan.buffs[k];
        if saved == nil then
            saved = v;
        end
        local working = working_buffs[k];
        if type(v) == "table" then
            for id, stacks in pairs(working) do
                if saved[id] ~= stacks then
                    return false;
                end
            end
            for id in pairs(saved) do
                if working[id] == nil then
                    return false;
                end
            end
        elseif working ~= saved then
            return false;
        end
    end
    return true;
end

local function plan_dd_text()
    if working_name == "" then
        return L["Saved plans"];
    elseif __sc_frame.calculator_frame.plan_unsaved then
        return "|cFFFF9933"..working_name.." *|r";
    end
    return working_name;
end

local function refresh_plan_state()
    local pframe = __sc_frame.calculator_frame;
    if not pframe.plan_dd then
        return;
    end
    local saved = __sc_p_char.calculator_saves[working_name];
    pframe.plan_unsaved = saved ~= nil and not plan_matches(saved);
    pframe.save_plan_btn:SetEnabled(pframe.plan_unsaved);
    pframe.delete_plan_btn:SetEnabled(saved ~= nil);
    libDD:UIDropDownMenu_SetText(pframe.plan_dd, plan_dd_text());
end

local function item_planner_add_slot(item_link)

    local inv_loc = select(4, C_Item.GetItemInfoInstant(item_link));
    if not inv_loc then
        return false;
    end
    local item_slots = inv_type_to_slot_ids[inv_loc];
    if not item_slots then
        return false;
    end
    local viable_slots = __sc_frame.calculator_frame.items.slots;

    local dst_slot;
    if viable_slots[item_slots[1]] then -- index 1 should always exist
        dst_slot = item_slots[1];
    end
    if item_slots[2] and
        viable_slots[item_slots[2]] and
        working_item_plan[item_slots[1]] and
        not working_item_plan[item_slots[2]] then

        dst_slot = item_slots[2];
    end

    if dst_slot then


        working_item_plan[dst_slot] = working_item_plan[dst_slot] or {};
        if not write_item_info_from_link(working_item_plan[dst_slot], item_link) then
            working_item_plan[dst_slot] = nil;
            return false;
        end
        if inv_loc == "INVTYPE_2HWEAPON" then
            -- 2H knocks out offhand
            working_item_plan[slots.SecondaryHandSlot] = {};
        elseif
            inv_loc == "INVTYPE_WEAPONOFFHAND" or
            inv_loc == "INVTYPE_SHIELD"  or
            inv_loc == "INVTYPE_HOLDABLE"  or
            (inv_loc == "INVTYPE_WEAPON" and dst_slot == slots.SecondaryHandSlot) then

            -- offhand knocks out 2H

            local mh = working_item_plan[slots.MainHandSlot];
            if mh and mh.link and select(4, C_Item.GetItemInfoInstant(mh.link)) == "INVTYPE_2HWEAPON" then

                working_item_plan[slots.MainHandSlot] = {};
            end
        end

        return true;
    end
    return false
end

-- a glow texture pulsing twice to show that something just changed; returns the function that plays it
local function add_flash(glow, peak)
    glow:SetBlendMode("ADD");
    glow:SetAlpha(0);
    local flash = glow:CreateAnimationGroup();
    for i, v in ipairs({ { 0, peak, 0.12 }, { peak, 0, 0.3 }, { 0, peak, 0.12 }, { peak, 0, 0.45 } }) do
        local a = flash:CreateAnimation("Alpha");
        a:SetFromAlpha(v[1]);
        a:SetToAlpha(v[2]);
        a:SetDuration(v[3]);
        a:SetOrder(i);
    end
    return function()
        flash:Stop();
        flash:Play();
    end;
end

-- arrow.flash(): an added copy of the arrow texture lights it up
local function add_arrow_flash(arrow, parent, tex_path, rotation)
    local glow = parent:CreateTexture(nil, "OVERLAY", nil, 7);
    glow:SetTexture(tex_path);
    glow:SetTexCoord(arrow:GetTexCoord());
    glow:SetRotation(rotation);
    glow:SetAllPoints(arrow);
    arrow.flash = add_flash(glow, 1);
end

local function update_calculator_item_frame(frame)

    local link = frame.link;
    local quality, tex, ilvl;

    if link then
        _, _, quality, ilvl, _, _, _, _, _, tex = C_Item.GetItemInfo(link);
    end

    if tex and quality then
        frame.icon:SetTexture(tex);
        frame.ilvl_fstr:SetText(tostring(ilvl or 0));
        frame.icon:Show();
        frame.ilvl_fstr:Show();

        if quality and ITEM_QUALITY_COLORS[quality] then
            local c = ITEM_QUALITY_COLORS[quality];
            --frame.bg:SetVertexColor(c.r, c.g, c.b, 1);
            frame.border:SetVertexColor(c.r, c.g, c.b, 1);
            frame.border:Show();
            frame.ilvl_fstr:SetTextColor(c.r, c.g, c.b, 1);
        else
            --frame.bg:SetVertexColor(1, 1, 1, 1);
            frame.border:Hide();
            frame.ilvl_fstr:SetTextColor(1, 1, 1, 1);
        end
    else
        frame.icon:Hide();
        frame.ilvl_fstr:Hide();
        frame.border:Hide();
    end
end

local plan_model_hands = {
    { slot = slots.MainHandSlot, name = "MAINHANDSLOT" },
    { slot = slots.SecondaryHandSlot, name = "SECONDARYHANDSLOT" },
};
local plan_model_weapon_slots = {
    [slots.MainHandSlot] = true,
    [slots.SecondaryHandSlot] = true,
    [slots.RangedSlot] = true,
    [slots.AmmoSlot] = true,
};

-- the weapon in a slot with the plan applied, nil when the slot ends up empty
local function plan_weapon_link(slot)
    local info = working_item_plan[slot];
    if info then
        return info.link;
    end
    return GetInventoryItemLink("player", slot);
end

local function is_two_hand(link)
    return link ~= nil and select(4, C_Item.GetItemInfoInstant(link)) == "INVTYPE_2HWEAPON";
end

-- the plan on the character: the worn gear, then each planned item tried on or its slot emptied; the weapons last,
-- the hands as they end up and the ranged weapon only with both hands empty (trying it on takes a hand)
local function update_plan_model(model, anything)
    model:SetShown(anything);
    if not anything then
        return;
    end
    model:SetUnit("player");
    model:SetRotation(model.rotation);
    model:SetCamDistanceScale(model.cam_scale);
    model:SetViewTranslation(model.pan_x, model.pan_y);
    for slot, info in pairs(working_item_plan) do
        if not plan_model_weapon_slots[slot] then
            if info.link then
                model:TryOn(info.link);
            else
                model:UndressSlot(slot);
            end
        end
    end

    local hand_links = {
        plan_weapon_link(slots.MainHandSlot),
        plan_weapon_link(slots.SecondaryHandSlot),
    };
    -- a planned 2H knocks out the off hand, a planned off hand knocks out a worn 2H
    if working_item_plan[slots.MainHandSlot] and not working_item_plan[slots.SecondaryHandSlot] and
        is_two_hand(hand_links[1]) then
        hand_links[2] = nil;
    elseif working_item_plan[slots.SecondaryHandSlot] and hand_links[2] and
        not working_item_plan[slots.MainHandSlot] and is_two_hand(hand_links[1]) then
        hand_links[1] = nil;
    end
    for i, hand in ipairs(plan_model_hands) do
        if hand_links[i] then
            model:TryOn(hand_links[i], hand.name);
        else
            model:UndressSlot(hand.slot);
        end
    end
    if not hand_links[1] and not hand_links[2] then
        local ranged_link = plan_weapon_link(slots.RangedSlot);
        if ranged_link then
            model:TryOn(ranged_link);
        end
    end
end

local function update_calculator_character_items(slot)

    __sc_frame.calculator_frame.calculator_plan_changed = true;
    if not slot then
        for s, v in pairs(__sc_frame.calculator_frame.items.slots) do

            v.old.link = GetInventoryItemLink("player", s);
            update_calculator_item_frame(v.old);
            if not v.new.link then
                if v.old.link then
                    v.cancel:Show();
                    v.cancel:SetText("-");
                else
                    v.cancel:Hide();
                    v.cancel:SetText("x");
                end
            end
        end
    else
        local v = __sc_frame.calculator_frame.items.slots[slot];
        v.old.link = GetInventoryItemLink("player", slot);
        update_calculator_item_frame(v.old);
        if not v.new.link then
            if v.old.link then
                v.cancel:Show();
                v.cancel:SetText("-");
            else
                v.cancel:Hide();
                v.cancel:SetText("x");
            end
        end
    end
    -- the worn gear under the plan changed
    update_plan_model(__sc_frame.calculator_frame.items.plan_model, next(working_item_plan) ~= nil);
end

-- gems
local function update_item_plan_slot_gems(frames, slot_info)

    for _, v in pairs(frames.gems) do
        v.gem_item_id = 0;
        v:Hide();
    end
    frames.gems_match.id = 0;
    frames.gems_match:Hide();

    -- Update gem frames
    local item_sockets = sc.item_sockets[slot_info.id];
    if not item_sockets then
        return;
    end

    local socket_bonus_matched = true;

    for i = 1, 3 do
        local socket_color = item_sockets[i+1]; -- first index reserved for bonus id
        if not socket_color then
            break;
        end

        if socket_color == sc.gem_type_flags.red then
            frames.gems[i].bg:SetVertexColor(1.0, 0.0, 0.0);
        elseif socket_color == sc.gem_type_flags.yellow then
            frames.gems[i].bg:SetVertexColor(1.0, 1.0, 0.0);
        elseif socket_color == sc.gem_type_flags.blue then
            frames.gems[i].bg:SetVertexColor(0.0, 0.5, 1.0);
        else
            -- meta
            frames.gems[i].bg:SetVertexColor(0.6, 0.6, 0.6);
        end

        frames.gems[i]:Show();

        local gem_item_id = slot_info["gem"..i];
        if not gem_item_id then
            socket_bonus_matched = false;
            frames.gems[i].icon:Hide();
        else
            frames.gems[i].gem_item_id = gem_item_id;
            local tex = select(10, C_Item.GetItemInfo(gem_item_id));
            frames.gems[i].icon:SetTexture(tex);
            frames.gems[i].icon:Show();
        end

        local gem_id = gem_item_id and sc.gem_items[gem_item_id];
        local gem = gem_id and sc.gems[gem_id];

        local gem_type = (gem and gem[2]) or 0;
        if bit.band(socket_color, gem_type) == 0 then
            -- gem and socket color mismatch
            socket_bonus_matched = false;
        end
    end

    if socket_bonus_matched and item_sockets[1] then
        frames.gems_match.id = item_sockets[1];
        frames.gems_match:Show();
    else
        frames.gems_match:Hide();
    end
end

-- bridge between active item plan and corresponding UI elements
local function update_calculator_item_planner()

    local pframe = __sc_frame.calculator_frame;
    pframe.calculator_plan_changed = true;

    local frame_slots = pframe.items.slots;

    local anything = false;
    for slot, v in pairs(frame_slots)  do

        if working_item_plan[slot] then
            local slot_info = working_item_plan[slot];
            anything = true;
            v.new.link = slot_info.link;
            update_calculator_item_frame(v.new);

            -- gems are part of the link
            local plan_key = (slot_info.link or "")..":"..(slot_info.enchant_id or 0);
            if v.plan_key and v.plan_key ~= plan_key then
                v.arrow.flash();
            end
            v.plan_key = plan_key;
            v.arrow:Show();
            v.new:Show();
            v.cancel:Show();
            v.cancel:SetText("x");
            v.enchant:Show();

            update_item_plan_slot_gems(v, slot_info);

            if slot_info.enchant_id then
                v.enchant.enchant_id = slot_info.enchant_id;
                v.enchant.icon:Show();
            elseif v.new.link then
                v.enchant.enchant_id = 0;
                v.enchant.icon:Hide();
            else
                v.enchant:Hide();
            end

            v.old.icon:SetAlpha(0.2);
            if v.old.link then
                v.old.bg:Hide();
            else
                v.old.bg:Show();
            end
        else
            v.new.link = nil;
            v.plan_key = nil;
            v.arrow:Hide();
            v.new:Hide();

            if v.old.link then
                v.cancel:Show();
                v.cancel:SetText("-");
            else
                v.cancel:Hide();
            end

            for k, vv in pairs(v.gems) do
                vv:Hide();
            end
            v.enchant:Hide();

            v.old.icon:SetAlpha(1);
            v.old.bg:Show();
        end
    end
    pframe.items_tab:set_changed(anything);
    pframe.items.item_add_tip:SetShown(not anything);
    update_plan_model(pframe.items.plan_model, anything);
    refresh_plan_state();
end

local function update_talent_picker()
    local talents_frame = __sc_frame.calculator_frame.talents;
    if not talents_frame.picker and talents_frame:IsVisible() then
        local room = talents_frame:GetHeight() + talents_frame.picker_y - bottom_button_space;
        talents_frame.picker = create_talent_picker(talents_frame, 5, talents_frame.picker_y, room, function(ranks)
            working_talents.custom_code = sc.talents.talent_code_from_ranks(ranks);
            talents_frame.talent_editbox:SetText(wowhead_talent_link(working_talents.custom_code));
        end);
    end
    if not talents_frame.picker then
        return;
    end
    talents_frame.picker:set(sc.talents.talent_code_ranks(working_talents.custom_code),
                             true,
                             sc.talents.talent_points_at_lvl(active_loadout().lvl));
    talents_frame.picker.frame:SetAlpha(working_talents.use_custom and 1.0 or 0.4);
end

local function update_talents_frame()

    local pframe =  __sc_frame.calculator_frame;
    local talents_frame =  pframe.talents;

    talents_frame.custom_talents_chk:SetChecked(working_talents.use_custom);
    pframe.talents_tab:set_changed(working_talents.use_custom);
    talents_frame.live_editbox:SetText(wowhead_talent_link(active_loadout().talents.code));
    talents_frame.live_editbox:SetCursorPosition(0);

    -- trigger editbox update
    talents_frame.talent_editbox:SetText("");
    talents_frame.talent_editbox:SetText(wowhead_talent_link(working_talents.custom_code));
    update_talent_picker();
end

local function update_buffs_frame(buffs_frame)

    sc.loadouts.force_update = true;

    local buffs_list_alpha;

    if buffs_frame.list_enabled() then
        buffs_list_alpha = 1.0;
    else
        buffs_list_alpha = 0.2;
    end
    if buffs_frame.on_update then
        buffs_frame.on_update();
    end

    local cfg = buffs_frame.buffs_cfg();

    for _, view in ipairs(buffs_frame.views) do

        local n = #view.filtered;
        local config_buffs = cfg[view.cfg_key];

        buffs_frame[view.side].select_all_buffs_checkbutton:SetChecked(next(config_buffs) ~= nil);

        for _, v in ipairs(buffs_frame[view.side].buffs) do
            v.checkbutton:Hide();
            v.checkbutton.__stacks_str:Hide();
            v.icon:Hide();
        end

        local buff_frame_idx = math.floor(buffs_frame[view.side].slider:GetValue());

        for _, v in ipairs(buffs_frame[view.side].buffs) do

            if buff_frame_idx > n then
                break;
            end
            local buff_info = view.buffs[view.filtered[buff_frame_idx]];
            v.checkbutton.buff_id = buff_info.id;

            if config_buffs[buff_info.id] then
                v.checkbutton:SetChecked(true);
                v.checkbutton.__stacks_str:SetText(tostring(config_buffs[buff_info.id]));
            else
                v.checkbutton:SetChecked(false);
                v.checkbutton.__stacks_str:SetText("0");
            end

            v.icon.tex:SetTexture((C_Spell.GetSpellTexture(buff_info.id)));

            local buff_name_max_len = 28;
            local name_appear =  buff_info.lname;
            getglobal(v.checkbutton:GetName() .. 'Text'):SetText(name_appear:sub(1, buff_name_max_len));
            local checkbutton_txt = getglobal(v.checkbutton:GetName() .. 'Text');

            local color = buff_categories_colors[buff_info.cat];
            checkbutton_txt:SetTextColor(color[1], color[2], color[3]);

            v.checkbutton:Show();
            v.checkbutton.__stacks_str:Show();
            v.icon:Show();

            buff_frame_idx = buff_frame_idx + 1;
        end
        buffs_frame[view.side].frame:SetAlpha(buffs_list_alpha);
    end
    for _, v in ipairs(buffs_frame.fadeable_checkboxes) do
        v:SetAlpha(buffs_list_alpha);
    end
end

local function effects_from_ui_stats_diff()

    local pframe = __sc_frame.calculator_frame;
    local frame = pframe.stats;
    local stats = frame.stat_fields;

    for k, v in pairs(stats) do
        working_stats[k] = 0;
    end

    -- Manual stats diff

    -- verify validity and run input expr 
    for _, v in pairs(stats) do

        local expr_str = v.editbox:GetText();

        local is_whitespace_expr = expr_str and string.match(expr_str, "%S") == nil;
        local is_valid_expr = string.match(expr_str, "[^-+0123456789. ()]") == nil

        local expr = nil;
        if is_valid_expr then
            expr = loadstring("return "..expr_str..";");
            if expr then
                v.editbox_val = expr();
                frame.is_valid = true;
            end
        end
        if is_whitespace_expr or not is_valid_expr or not expr then

            v.editbox_val = 0;
            if not is_whitespace_expr then
                frame.is_valid = false;
                return working_stats;
            end
        end
    end

    local anything = false;
    for k, v in pairs(stats) do
        local val = v.editbox_val;
        if val ~= 0 then
            anything = true;
        end
        working_stats[k] = val;
    end
    pframe.stats_tab:set_changed(anything);

    frame.is_valid = true;

    return working_stats;
end

local function load_calculator_plan(plan)

    local pframe = __sc_frame.calculator_frame;

    clear_table(working_item_plan);
    for slot, v in pairs(plan.items) do
        -- do deep copy
        working_item_plan[slot] = {};
        for kk, vv in pairs(v) do
            working_item_plan[slot][kk] = vv;
        end
    end

    for stats_key, v in pairs(pframe.stats.stat_fields) do
        v.editbox:SetText(saved_stat_text(plan, stats_key));
    end

    for k, v in pairs(default_talents_plan) do
        if not plan.talents[k] then
            working_talents[k] = v;
        else
            working_talents[k] = plan.talents[k];
        end
    end
    for k, v in pairs(default_buffs_plan) do
        if type(v) == "table" then
            working_buffs[k] = {};
            if plan.buffs[k] then
                for kk, vv in pairs(plan.buffs[k]) do
                    working_buffs[k][kk] = vv;
                end
            end
        else
            if plan.buffs[k] == nil then
                working_buffs[k] = v;
            else
                working_buffs[k] = plan.buffs[k];
            end
        end
    end
    wipe(forced_buffs_lname_to_id);
    for _, cfg_key in ipairs({"player_buffs", "target_buffs"}) do
        for id in pairs(working_buffs[cfg_key]) do
            local lname = C_Spell.GetSpellName(id);
            if lname then
                forced_buffs_lname_to_id[lname] = id;
            end
        end
    end
    update_talents_frame();
    update_buffs_frame(pframe.buffs);
end

local function save_calculator_plan(plan_name)
    if plan_name == "" then
        return;
    end
    local pframe = __sc_frame.calculator_frame;

    local plan = {items = {}, stats = {}, talents = {}, buffs = {}};

    -- items
    for k, v in pairs(working_item_plan) do
        plan.items[k] = {};
        for kk, vv in pairs(v) do
            plan.items[k][kk] = vv;
        end
    end
    -- stats
    for k, v in pairs(pframe.stats.stat_fields) do
        local txt = v.editbox:GetText();
        if txt ~= "" then
            plan.stats[k] = txt;
        end
    end
    -- talents
    plan.talents.use_custom = working_talents.use_custom;
    plan.talents.custom_code = working_talents.custom_code;

    -- buffs
    plan.buffs.use_custom = working_buffs.use_custom;
    plan.buffs.preserve_active = working_buffs.preserve_active;
    plan.buffs.player_buffs = {};
    for k, v in pairs(working_buffs.player_buffs) do
        plan.buffs.player_buffs[k] = v;
    end
    plan.buffs.target_buffs = {};
    for k, v in pairs(working_buffs.target_buffs) do
        plan.buffs.target_buffs[k] = v;
    end

    __sc_p_char.calculator_saves[plan_name] = plan;

    pframe.plan_dd.init_func();
end


local effects_diff_on_arrow_tooltip = {};
empty_effects(effects_diff_on_arrow_tooltip);
local new_item_buffer = {};
local old_item_buffer = {};

local item_planner_gem_enchant_dropdown;
local item_planner_gem_enchant_dropdown_entries = {};
local item_planner_gem_enchant_dropdown_filtered = {};
local item_planner_gem_enchant_dropdown_rows_count = 12;
local item_planner_enchant_icon_tex = "Interface\\Icons\\Trade_Engraving";
local temporary_enchants = {};
for _, enchant_id in pairs(sc.temp_enchant_spells) do
    temporary_enchants[enchant_id] = true;
end
local item_planner_dropdown_check_tex = "Interface\\Buttons\\UI-CheckBox-Check";
local item_planner_dropdown_none_tex = "Interface\\Buttons\\UI-GroupLoot-Pass-Up";
local item_planner_dropdown_missing_tex = "Interface\\Icons\\INV_Misc_QuestionMark";

-- Set i'th colon-separated field in item links while preserving everything else.
local function item_link_set_field(link, field_idx, field_value)
    if type(link) ~= "string" or type(field_idx) ~= "number" or field_idx < 1 then
        return link;
    end

    local prefix, fields_str, suffix = link:match("^(.-item:)([^|]*)(.*)$");
    if not prefix then
        return link;
    end

    local fields = {};
    local start_idx = 1;
    while true do
        local split_idx = string.find(fields_str, ":", start_idx, true);
        if not split_idx then
            fields[#fields + 1] = string.sub(fields_str, start_idx);
            break;
        end
        fields[#fields + 1] = string.sub(fields_str, start_idx, split_idx - 1);
        start_idx = split_idx + 1;
    end

    while #fields < field_idx do
        fields[#fields + 1] = "";
    end
    fields[field_idx] = field_value or "";

    return prefix..table.concat(fields, ":")..suffix;
end

local function item_planner_gem_enchant_dropdown_refresh_rows()
    local frame = item_planner_gem_enchant_dropdown;

    local offset = math.floor(frame.slider:GetValue() or 0);
    for i, row in ipairs(frame.rows) do
        local entry = item_planner_gem_enchant_dropdown_filtered[offset + i];
        if entry then
            row.entry_id = entry.id;
            if entry.is_none then
                row.label:SetText(entry.lname);
            else
                row.label:SetText(entry.lname.." ("..entry.id..")");
            end
            row.label:SetTextColor(entry.r or 1, entry.g or 1, entry.b or 1, 1);
            row.icon:SetTexture(entry.tex or item_planner_dropdown_missing_tex);
            row.icon:Show();
            local is_active =
                (entry.is_none and frame.active_id == 0) or
                (not entry.is_none and frame.active_id == entry.id);
            if is_active then
                row.check:Show();
            else
                row.check:Hide();
            end
            row:Show();
        else
            row.entry_id = nil;
            row.icon:Hide();
            row.check:Hide();
            row:Hide();
        end
    end
end

local function item_planner_gem_enchant_dropdown_filter()
    local frame = item_planner_gem_enchant_dropdown;

    clear_table(item_planner_gem_enchant_dropdown_filtered);
    local query = string.lower(frame.search:GetText() or "");

    if query == "" then
        for i, v in ipairs(item_planner_gem_enchant_dropdown_entries) do
            item_planner_gem_enchant_dropdown_filtered[i] = v;
        end
    else
        local n = 0;
        if item_planner_gem_enchant_dropdown_entries[1] and item_planner_gem_enchant_dropdown_entries[1].is_none then
            n = 1;
            item_planner_gem_enchant_dropdown_filtered[1] = item_planner_gem_enchant_dropdown_entries[1];
        end
        for i = 2, #item_planner_gem_enchant_dropdown_entries do
            local v = item_planner_gem_enchant_dropdown_entries[i];
            if string.find(v.search_lname, query, 1, true) or
                string.find(v.search_id, query, 1, true) then
                n = n + 1;
                item_planner_gem_enchant_dropdown_filtered[n] = v;
            end
        end
    end

    local max_offset = math.max(0, #item_planner_gem_enchant_dropdown_filtered - item_planner_gem_enchant_dropdown_rows_count);
    frame.slider:SetMinMaxValues(0, max_offset);
    frame.slider:SetValue(math.min(frame.slider:GetValue() or 0, max_offset));
    item_planner_gem_enchant_dropdown_refresh_rows();
end

local function item_planner_gem_enchant_dropdown_build_entries(mode, active_id)

    clear_table(item_planner_gem_enchant_dropdown_entries);

    local frame = item_planner_gem_enchant_dropdown;
    frame.active_id = tonumber(active_id) or 0;
    if frame.active_id < 0 then
        frame.active_id = 0;
    end

    local n = 0;
    local retry_needed = false;
    if mode == "gem" then
        for item_id in pairs(sc.gem_items) do
            local lname, _, quality, _, _, _, _, _, _, tex = C_Item.GetItemInfo(item_id);
            if not lname then
                retry_needed = true;
            end
            lname = tostring(lname or item_id);
            local color = ITEM_QUALITY_COLORS[quality or 0] or ITEM_QUALITY_COLORS[1];
            n = n + 1;
            item_planner_gem_enchant_dropdown_entries[n] = {
                id = item_id,
                lname = lname,
                search_lname = string.lower(lname),
                search_id = tostring(item_id),
                tex = tex,
                r = color.r,
                g = color.g,
                b = color.b,
            };
        end
    else
        for enchant_id, lname in pairs(sc.enchant_id_to_lname) do
            -- filter out some enchants intended as ilvl based suffix scaling effect
            if (sc.enchants[enchant_id] and
                sc.enchant_effects[sc.enchants[enchant_id][1]] and
                sc.enchant_effects[sc.enchants[enchant_id][1]][1][sc.aura_idx_value] ~= 0) or
                (sc.enchant_procs[enchant_id] and not temporary_enchants[enchant_id]) then

                n = n + 1;
                item_planner_gem_enchant_dropdown_entries[n] = {
                    id = enchant_id,
                    lname = lname,
                    search_lname = string.lower(lname),
                    search_id = tostring(enchant_id),
                    tex = item_planner_enchant_icon_tex,
                    r = 1,
                    g = 1,
                    b = 1,
                };
            end
        end
    end

    table.sort(item_planner_gem_enchant_dropdown_entries, function(a, b)
        if a.search_lname == b.search_lname then
            return a.id < b.id;
        end
        return a.search_lname < b.search_lname;
    end);

    table.insert(item_planner_gem_enchant_dropdown_entries, 1, {
        id = 0,
        lname = "None",
        search_lname = "none",
        search_id = "0",
        tex = item_planner_dropdown_none_tex,
        r = 1, g = 1, b = 1,
        is_none = true,
    });
    return retry_needed;
end

local function item_planner_gem_enchant_dropdown_create(parent)

    local click_catcher = CreateFrame("Frame", nil, UIParent);
    click_catcher:SetAllPoints(UIParent);
    click_catcher:EnableMouse(true);
    click_catcher:SetFrameStrata("DIALOG");
    click_catcher:Hide();

    local frame = CreateFrame("Frame", nil, parent, "BackdropTemplate");
    frame:SetSize(262, 250);
    frame:SetFrameStrata("DIALOG");
    frame:SetClampedToScreen(true);
    frame:EnableMouse(true);
    frame:SetScript("OnMouseDown", function()
        -- Consume clicks inside dropdown so only outside clicks close it.
    end);
    frame:Hide();
    frame.click_catcher = click_catcher;
    click_catcher:SetFrameLevel(frame:GetFrameLevel() - 1);
    click_catcher:SetScript("OnMouseDown", function()
        frame:Hide();
    end);
    frame:SetBackdrop({
        bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 16,
        insets = { left = 3, right = 3, top = 3, bottom = 3 }
    });
    frame:SetBackdropColor(0, 0, 0, 0.95);
    frame:SetBackdropBorderColor(1, 0.82, 0, 1);
    frame:SetScript("OnHide", function(self)
        self.click_catcher:Hide();
        self.search:ClearFocus();
        GameTooltip:Hide();
    end);
    frame:SetScript("OnShow", function(self)
        self.click_catcher:Show();
    end);

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal");
    title:SetPoint("TOPLEFT", 8, -7);
    title:SetText("Select");
    frame.title = title;

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton");
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2);
    close:SetScript("OnClick", function()
        frame:Hide();
    end);

    local search = CreateFrame("EditBox", nil, frame, "InputBoxTemplate");
    search:SetPoint("TOPLEFT", 8, -24);
    search:SetSize(160, 15);
    search:SetAutoFocus(false);
    search:SetScript("OnTextChanged", function(self)
        local txt = self:GetText() or "";
        if txt == "" then
            frame.search_empty_label:Show();
        else
            frame.search_empty_label:Hide();
        end
        item_planner_gem_enchant_dropdown_filter();
    end);
    search:SetScript("OnEscapePressed", function(self)
        self:ClearFocus();
        frame:Hide();
    end);
    frame.search = search;

    local search_empty = frame:CreateFontString(nil, "OVERLAY", font);
    search_empty:SetPoint("LEFT", search, 5, 0);
    search_empty:SetText(L["Search name or ID"]);
    frame.search_empty_label = search_empty;

    local list = CreateFrame("Frame", nil, frame, "BackdropTemplate");
    list:SetPoint("TOPLEFT", 8, -45);
    list:SetSize(246, 197);
    list:EnableMouseWheel(true);
    list:SetBackdrop({
        bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeSize = 1,
    });
    list:SetBackdropColor(0, 0, 0, 0.6);
    list:SetBackdropBorderColor(0.4, 0.4, 0.4, 1);
    frame.list = list;

    local slider = CreateFrame("Slider", "__sc_frame_item_planner_dropdown_slider", list, "UIPanelScrollBarTrimTemplate");
    -- template handler scrolls the parent as a ScrollFrame, list is a plain Frame
    slider:SetScript("OnValueChanged", nil);
    slider:SetOrientation("VERTICAL");
    slider:SetPoint("RIGHT", list, "RIGHT", 0, 0);
    slider:SetHeight(list:GetHeight() - 34);
    slider.scrollStep = 1;
    slider:SetValueStep(1);
    slider:SetMinMaxValues(0, 0);
    slider:SetValue(0);
    slider:SetObeyStepOnDrag(true);
    slider:SetScript("OnValueChanged", function(self, value)
        local snapped = math.floor(value + 0.5);
        if snapped ~= value then
            self:SetValue(snapped);
            return;
        end
        item_planner_gem_enchant_dropdown_refresh_rows();
    end);
    local slider_bg = slider:CreateTexture(nil, "BACKGROUND");
    slider_bg:SetAllPoints(slider);
    slider_bg:SetColorTexture(0, 0, 0, 0.5);
    frame.slider = slider;

    list:SetScript("OnMouseWheel", function(self, delta)
        local min_val, max_val = frame.slider:GetMinMaxValues();
        local val = frame.slider:GetValue() - delta;
        val = math.max(min_val, math.min(max_val, val));
        if val ~= frame.slider:GetValue() then
            frame.slider:SetValue(val);
        end
    end);

    frame.rows = {};
    for i = 1, item_planner_gem_enchant_dropdown_rows_count do
        local row = CreateFrame("Button", nil, list);
        row:SetSize(214, 15);
        row:SetPoint("TOPLEFT", list, 3, -2 - (i - 1) * 15);
        row:EnableMouse(true);

        local bg = row:CreateTexture(nil, "BACKGROUND");
        bg:SetAllPoints(row);
        bg:SetColorTexture(1, 1, 1, 0.02);
        row.bg = bg;

        local hl = row:CreateTexture(nil, "HIGHLIGHT");
        hl:SetAllPoints(row);
        hl:SetColorTexture(1, 1, 1, 0.18);

        local icon = row:CreateTexture(nil, "ARTWORK");
        icon:SetSize(13, 13);
        icon:SetPoint("LEFT", row, "LEFT", 1, 0);
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92);
        row.icon = icon;

        local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
        label:SetPoint("LEFT", icon, "RIGHT", 3, 0);
        label:SetWidth(182);
        label:SetJustifyH("LEFT");
        label:SetWordWrap(false);
        row.label = label;

        local check = row:CreateTexture(nil, "OVERLAY");
        check:SetTexture(item_planner_dropdown_check_tex);
        check:SetSize(12, 12);
        check:SetPoint("RIGHT", row, "RIGHT", -2, 0);
        check:SetVertexColor(0.2, 1.0, 0.2, 1.0);
        check:Hide();
        row.check = check;

        row:SetScript("OnClick", function(self)
            if self.entry_id == nil then
                return;
            end

            local selected_id = tonumber(self.entry_id) or 0;
            local slot_id = frame.slot_id;
            local changed = false;

            if slot_id and working_item_plan[slot_id] then
                local slot_info = working_item_plan[slot_id];
                if frame.mode == "gem" and frame.gem_index then
                    local gem_key = "gem"..frame.gem_index;
                    local old_id = tonumber(slot_info[gem_key]) or 0;
                    if old_id ~= selected_id then
                        if selected_id == 0 then
                            slot_info[gem_key] = nil;
                        else
                            slot_info[gem_key] = selected_id;
                        end
                        if slot_info.link then
                            slot_info.link = item_link_set_field(
                                slot_info.link,
                                2 + frame.gem_index,
                                selected_id == 0 and "" or tostring(selected_id)
                            );
                        end
                        changed = true;
                    end
                elseif frame.mode == "enchant" then
                    local old_id = tonumber(slot_info.enchant_id) or 0;
                    if old_id ~= selected_id then
                        if selected_id == 0 then
                            slot_info.enchant_id = nil;
                        else
                            slot_info.enchant_id = selected_id;
                        end
                        if slot_info.link then
                            slot_info.link = item_link_set_field(
                                slot_info.link,
                                2,
                                selected_id == 0 and "" or tostring(selected_id)
                            );
                        end
                        changed = true;
                    end
                end
            end

            if changed then
                update_calculator_item_planner();
            end
            frame:Hide();
        end);
        row:SetScript("OnEnter", function(self)
            if not self.entry_id then
                return;
            end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
            if frame.mode == "gem" then
                GameTooltip:SetItemByID(self.entry_id);
            else
                local title = sc.enchant_id_to_lname[self.entry_id];
                if title then
                    title = title.." ("..self.entry_id..")";
                else
                    title = tostring(self.entry_id);
                end
                GameTooltip:SetText(title);
                local spell_ids = sc.enchants[self.entry_id];
                if spell_ids then
                    for _, spell_id in ipairs(spell_ids) do
                        if spell_id > 0 then
                            local spell_name = C_Spell.GetSpellName(spell_id);
                            if spell_name then
                                GameTooltip:AddLine(spell_name.." ("..spell_id..")");
                            else
                                GameTooltip:AddLine(tostring(spell_id));
                            end
                        end
                    end
                end
            end
            GameTooltip:Show();
        end);
        row:SetScript("OnLeave", function()
            GameTooltip:Hide();
        end);

        frame.rows[i] = row;
    end

    item_planner_gem_enchant_dropdown = frame;
    return frame;
end


local failed_retries = 0;
local max_retries = 5;
-- C_Timer cannot call with arguments
local gem_enchant_dd_mode, gem_enchant_dd_active_id;
local function item_planner_gem_enchant_dropdown_refresh()

    local mode = gem_enchant_dd_mode;
    local active_id = gem_enchant_dd_active_id;

    local retry_needed = item_planner_gem_enchant_dropdown_build_entries(mode, active_id);
    item_planner_gem_enchant_dropdown_filter();
    if retry_needed and failed_retries < max_retries then
        failed_retries = failed_retries + 1;
        C_Timer.After(0.5, item_planner_gem_enchant_dropdown_refresh);
        item_planner_gem_enchant_dropdown.title:SetText(L["Loading gems ..."]);
    else
        failed_retries = 0;
        if mode == "gem" then
            item_planner_gem_enchant_dropdown.title:SetText(L["Select gem"]);
        else
            item_planner_gem_enchant_dropdown.title:SetText(L["Select enchant"]);
        end
    end

end

local function item_planner_gem_enchant_dropdown_open(anchor, mode, active_id, slot_id, gem_index)

    local frame = item_planner_gem_enchant_dropdown;
    frame.mode = mode;
    frame.slot_id = slot_id;
    frame.gem_index = gem_index;
    frame:ClearAllPoints();
    frame:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2);

    frame.search:SetText("");
    frame.search_empty_label:Show();
    frame.slider:SetValue(0);

    gem_enchant_dd_mode = mode;
    gem_enchant_dd_active_id = active_id;
    item_planner_gem_enchant_dropdown_refresh();

    frame:Show();
end

local function create_calculator_items_subframe(pframe)

    item_planner_gem_enchant_dropdown_create(pframe.items);

    local f, f_txt;

    -- Item upgrade planner tabbed subframe
    local slots_order = {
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
        "AmmoSlot",
    };

    local slot_size = 28;
    -- the item button frame of the classic character sheet, drawn over the icon
    local function add_slot_frame(f)
        local t = f:CreateTexture(nil, "ARTWORK", nil, 1);
        t:SetTexture("Interface\\Buttons\\UI-Quickslot2");
        t:SetSize(slot_size * 64 / 37, slot_size * 64 / 37);
        t:SetPoint("CENTER");
    end
    local slot_padding = 9;
    -- the visible width of the cell border; a cell reaches half the gap plus half of it past the icon, so two
    -- neighbouring cells share one border
    local cell_border = 5;
    local panel_pad = (slot_padding + cell_border) / 2;
    local cell_fill = {
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        tile = true,
        tileSize = 32,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    };
    local cell_edge = {
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 16,
    };
    local cell_filled = {
        bgFile = cell_fill.bgFile,
        tile = true,
        tileSize = 32,
        insets = cell_fill.insets,
        edgeFile = cell_edge.edgeFile,
        edgeSize = cell_edge.edgeSize,
    };
    local function slot_cell(parent, backdrop)
        local cell = CreateFrame("Frame", nil, parent, "BackdropTemplate");
        cell:SetBackdrop(backdrop);
        if backdrop.bgFile then
            cell:SetBackdropColor(1, 1, 1, 0.9);
        end
        if backdrop.edgeFile then
            cell:SetBackdropBorderColor(0.8, 0.7, 0.5, 1);
        end
        return cell;
    end
    local cancel_gap = panel_pad + 2;
    -- between a slot and its planned item, the arrow sits in it
    local plan_gap = 22;
    local gem_icon_size = 10;
    -- gems, then enchant and socket bonus, past the planned item's frame
    local gems_offset = 3 + gem_icon_size;
    local enchant_offset = gems_offset + gem_icon_size + 3;
    -- the planned item's frame also holds its gems and enchant
    local plan_extras = enchant_offset + 4;
    local cancel_size = 16;
    -- the strip below the divider at the bottom
    local bottom_strip_height = 36;
    local weapons_row_y = bottom_strip_height + cancel_size + cancel_gap + 1;
    local slots_realign_to = {
        HeadSlot = {
            align_from = "LEFT", panchor = "TOPLEFT",
            px_offset = cancel_size + cancel_gap, py_offset = -26,
            x_between = 0, y_between = -(slot_size + slot_padding)
        },
        HandsSlot = {
            align_from = "RIGHT", panchor = "TOPRIGHT",
            px_offset = -(cancel_size + cancel_gap), py_offset = -26,
            x_between = 0, y_between = -(slot_size + slot_padding)
        },
        -- centred between the columns: the middle of the four slots
        MainHandSlot = {
            align_from = "BOTTOM", panchor = "BOTTOM",
            px_offset = -1.5 * (slot_size + slot_padding), py_offset = weapons_row_y,
            x_between = slot_size + slot_padding, y_between = 0
        },
    };

    local items_max_y_offset = 0;

    -- between the columns like on the character sheet, under the slots (the weapons row covers its feet); shown
    -- instead of the tip once the plan has changes, drag to rotate
    local model_inset = cancel_size + cancel_gap + 2 * slot_size + plan_gap + plan_extras + panel_pad + 3;
    -- the top of the weapons' planned item boxes; the camera leaves about 40 empty below the feet and above the head,
    -- the model starts at the top of the subframe (higher would cover the subtabs)
    local weapons_plan_top = weapons_row_y + 2 * slot_size + plan_gap + plan_extras + panel_pad + 1;
    local function plan_cursor_item()
        local kind, _, link = GetCursorInfo();
        if kind ~= "item" or not link or not item_planner_add_slot(link) then
            return false;
        end
        ClearCursor();
        update_calculator_item_planner();
        return true;
    end
    local items_area = pframe.items;
    items_area:EnableMouse(true);
    items_area:SetScript("OnReceiveDrag", plan_cursor_item);
    items_area:SetScript("OnMouseDown", plan_cursor_item);
    -- the area covers the window's background, it still moves the window
    items_area:RegisterForDrag("LeftButton");
    items_area:SetScript("OnDragStart", function()
        __sc_frame:StartMoving();
    end);
    items_area:SetScript("OnDragStop", function()
        __sc_frame:StopMovingOrSizing();
    end);

    local model = CreateFrame("DressUpModel", nil, pframe.items);
    model:SetPoint("TOPLEFT", model_inset, 0);
    model:SetPoint("BOTTOMRIGHT", -model_inset, weapons_plan_top - 24);
    -- above the area, which takes left drags to move the window
    model:SetFrameLevel(pframe.items:GetFrameLevel() + 1);
    model.rotation = 0;
    model.cam_scale = 1;
    model.pan_x = 0;
    model.pan_y = 0;
    model:EnableMouse(true);
    model:EnableMouseWheel(true);
    model:SetScript("OnMouseWheel", function(self, delta)
        self.cam_scale = math.max(0.4, math.min(1, self.cam_scale - 0.1 * delta));
        self:SetCamDistanceScale(self.cam_scale);
    end);
    model:SetScript("OnMouseDown", function(self, btn)
        if plan_cursor_item() then
            return;
        end
        if btn == "LeftButton" then
            self.drag_x = GetCursorPosition();
            self.drag_rotation = self.rotation;
        elseif btn == "RightButton" then
            self.pan_cursor_x, self.pan_cursor_y = GetCursorPosition();
            self.pan_start_x, self.pan_start_y = self.pan_x, self.pan_y;
        end
    end);
    model:SetScript("OnUpdate", function(self)
        if self.drag_x then
            if IsMouseButtonDown("LeftButton") then
                self.rotation = self.drag_rotation + (GetCursorPosition() - self.drag_x) * 0.02;
                self:SetRotation(self.rotation);
            else
                self.drag_x = nil;
            end
        end
        if self.pan_cursor_x then
            if IsMouseButtonDown("RightButton") then
                local x, y = GetCursorPosition();
                local scale = self:GetEffectiveScale();
                local max_x, max_y = 0.5 * self:GetWidth(), 0.5 * self:GetHeight();
                self.pan_x = math.max(-max_x, math.min(max_x, self.pan_start_x + (x - self.pan_cursor_x) / scale));
                self.pan_y = math.max(-max_y, math.min(max_y, self.pan_start_y + (y - self.pan_cursor_y) / scale));
                self:SetViewTranslation(self.pan_x, self.pan_y);
            else
                self.pan_cursor_x = nil;
            end
        end
    end);
    model:SetScript("OnReceiveDrag", plan_cursor_item);
    model:Hide();
    pframe.items.plan_model = model;

    pframe.items.slots = {};
    pframe.items:HookScript("OnShow", function()
        update_calculator_character_items();
    end);
    pframe.items:HookScript("OnHide", function()
        if item_planner_gem_enchant_dropdown then
            item_planner_gem_enchant_dropdown:Hide();
        end
    end);

    local arrow_tex_path = "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up";
    local x_offset, y_offset, pos;
    for _, slot in ipairs(slots_order) do

        if slots_realign_to[slot] then
            pos = slots_realign_to[slot];
            x_offset = 0;
            y_offset = 0;
        end

        -- SOURCE ITEM SLOT FRAME
        local slotf = CreateFrame("Frame", nil, pframe.items);
        slotf:SetFrameLevel(pframe.items:GetFrameLevel() + 3);

        slotf:SetSize(slot_size, slot_size);
        slotf:SetPoint(
            pos.align_from,
            pframe.items,
            pos.panchor,
            pos.px_offset + x_offset,
            pos.py_offset + y_offset
        );

        x_offset = x_offset + pos.x_between;
        y_offset = y_offset + pos.y_between;
        items_max_y_offset = math.min(items_max_y_offset, y_offset+pos.py_offset);

        local slot_id, empty_tex = GetInventorySlotInfo(slot);

        slotf.slot = slot_id;

        slotf.bg = slotf:CreateTexture(nil, "BACKGROUND");
        slotf.bg:SetAllPoints(slotf);
        slotf.bg:SetTexture(empty_tex);
        slotf.bg:SetVertexColor(0.6, 0.6, 0.6, 1);
        add_slot_frame(slotf);

        slotf.icon = slotf:CreateTexture(nil, "ARTWORK");
        slotf.icon:SetAllPoints(slotf);
        slotf.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92);
        --slotf.icon:SetAlpha(0.4);

        slotf.ilvl_fstr = slotf:CreateFontString(nil, "OVERLAY");
        slotf.ilvl_fstr:SetFontObject(NumberFontNormalSmall)
        local fp, _, flags = slotf.ilvl_fstr:GetFont();
        slotf.ilvl_fstr:SetFont(fp, 10, "THICKOUTLINE");
        slotf.ilvl_fstr:SetPoint("TOP", 0, -1);

        slotf.border = slotf:CreateTexture(nil, "OVERLAY");
        slotf.border:SetTexture("Interface\\Common\\WhiteIconFrame");
        slotf.border:SetBlendMode("BLEND");
        slotf.border:SetSize(slot_size+2, slot_size+2);
        slotf.border:SetPoint("TOPLEFT", -1, 1);

        slotf:SetScript("OnEnter", function(self)
            if self.link then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                GameTooltip:SetHyperlink(self.link);
                GameTooltip:Show();
            end
        end);
        slotf:SetScript("OnLeave", function(self)
            GameTooltip:Hide();
        end);

        slotf:SetScript("OnReceiveDrag", plan_cursor_item);
        slotf:SetScript("OnMouseDown", function(self, btn)
            if plan_cursor_item() then
                return;
            end
            if not self.link or not IsModifiedClick("CHATLINK") or btn ~= "LeftButton" then
                return;
            end
            HandleModifiedItemClick(self.link);
        end);

        f = slotf:CreateTexture(nil, "OVERLAY");
        f:SetTexture(arrow_tex_path);
        f:SetTexCoord(0.3, 0.7, 0.3, 0.7);
        f:SetSize(8, 8);
        f.slot = slot_id;
        local arrow_rotation = 0;
        if pos.align_from == "LEFT" then
            slotf.expand_point = "RIGHT";
            slotf.expand_y_dir = 0;
            slotf.expand_x_dir = 1;
        elseif pos.align_from == "RIGHT" then
            slotf.expand_point = "LEFT";
            slotf.expand_y_dir = 0;
            slotf.expand_x_dir = -1;
            f:SetRotation(3.14592);
            arrow_rotation = 3.14592;
        else
            slotf.expand_point = "TOP";
            slotf.expand_y_dir = 1;
            slotf.expand_x_dir = 0;
            f:SetRotation(3.14592/2);
            arrow_rotation = 3.14592/2;
        end
        local arrowf = f;
        add_arrow_flash(arrowf, slotf, arrow_tex_path, arrow_rotation);

        local arrow_offset = plan_gap / 2 + 4;
        f:SetPoint(slotf.expand_point, arrow_offset*slotf.expand_x_dir, arrow_offset*slotf.expand_y_dir);
        f:SetScript("OnEnter", function(self)

            if not self.slot or not working_item_plan[self.slot] then
                return;
            end

            local loadout, effects, effects_finalized, update_id = update_loadout_and_effects();

            cpy_effects(effects_diff_on_arrow_tooltip, effects);

            new_item_buffer[self.slot] = {};
            write_item_info_from_link(new_item_buffer[self.slot], working_item_plan[self.slot].link);

            if loadout.item_links[self.slot] then
                old_item_buffer[self.slot] = {};
                write_item_info_from_link(old_item_buffer[self.slot], loadout.item_links[self.slot]);
            end
            local included = apply_items_cmp(
                loadout, effects_diff_on_arrow_tooltip, new_item_buffer, old_item_buffer,
                true, true, true
            );
            new_item_buffer[self.slot] = nil;
            old_item_buffer[self.slot] = nil;

            GameTooltip:SetOwner(self, "ANCHOR_RIGHT");

            GameTooltip:SetText(L["Changes"]);

            effects_finalize_forced(loadout, effects_diff_on_arrow_tooltip);
            local stat_diffs = stats_diff_format(loadout, effects_finalized, effects_diff_on_arrow_tooltip);

            if config.settings.tooltip_item_included_changes and included ~= 0 then
                GameTooltip:AddLine(item_cmp_included_changes_str(included, 0));
            end
            GameTooltip:AddLine(stat_diffs);
            GameTooltip:Show();
        end);
        f:SetScript("OnLeave", function(self)
            GameTooltip:Hide();
        end);


        -- DESTINATION ITEM SLOT FRAME, in a cell that also holds its gems and enchant
        local new_cell = slot_cell(slotf, cell_filled);
        local new_itemf = CreateFrame("Frame", nil, slotf);
        new_itemf:SetFrameLevel(new_cell:GetFrameLevel() + 1);
        new_cell:SetPoint(
            "TOPLEFT",
            new_itemf,
            "TOPLEFT",
            -panel_pad + math.min(0, plan_extras * slotf.expand_x_dir),
            panel_pad + plan_extras * slotf.expand_y_dir
        );
        new_cell:SetSize(
            slot_size + 2 * panel_pad + plan_extras * math.abs(slotf.expand_x_dir),
            slot_size + 2 * panel_pad + plan_extras * slotf.expand_y_dir
        );
        -- follows the item's own shown flag, also while the planner is hidden
        local function sync_new_cell()
            new_cell:SetShown(new_itemf:IsShown());
        end
        sync_new_cell();
        hooksecurefunc(new_itemf, "Show", sync_new_cell);
        hooksecurefunc(new_itemf, "Hide", sync_new_cell);
        hooksecurefunc(new_itemf, "SetShown", sync_new_cell);

        new_itemf:SetSize(slot_size, slot_size);
        new_itemf:SetPoint(
            slotf.expand_point,
            slotf,
            (slot_size + plan_gap)*slotf.expand_x_dir,
            (slot_size + plan_gap)*slotf.expand_y_dir
        );

        new_itemf.bg = new_itemf:CreateTexture(nil, "BACKGROUND");
        new_itemf.bg:SetAllPoints(new_itemf);
        new_itemf.bg:SetTexture(empty_tex);
        new_itemf.bg:SetVertexColor(0.6, 0.6, 0.6, 1);
        add_slot_frame(new_itemf);

        new_itemf.icon = new_itemf:CreateTexture(nil, "ARTWORK");
        new_itemf.icon:SetAllPoints(new_itemf);
        new_itemf.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92);

        new_itemf.ilvl_fstr = new_itemf:CreateFontString(nil, "OVERLAY");
        new_itemf.ilvl_fstr:SetFontObject(NumberFontNormalSmall)
        local fp, _, flags = new_itemf.ilvl_fstr:GetFont();
        new_itemf.ilvl_fstr:SetFont(fp, 10, "THICKOUTLINE");
        new_itemf.ilvl_fstr:SetPoint("TOP", 0, -1);

        new_itemf.border = new_itemf:CreateTexture(nil, "OVERLAY");
        new_itemf.border:SetTexture("Interface\\Common\\WhiteIconFrame");
        new_itemf.border:SetBlendMode("BLEND");
        new_itemf.border:SetSize(slot_size+2, slot_size+2);
        new_itemf.border:SetPoint("TOPLEFT", -1, 1);

        new_itemf:SetScript("OnEnter", function(self)
            if self.link then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                GameTooltip:SetHyperlink(self.link);
                GameTooltip:Show();
            end
        end);
        new_itemf:SetScript("OnLeave", function(self)
            GameTooltip:Hide();
        end);
        new_itemf:SetScript("OnReceiveDrag", plan_cursor_item);
        new_itemf:SetScript("OnMouseDown", plan_cursor_item);

        local plus_tex = "Interface\\Buttons\\UI-PlusButton-Up";
        -- Gem slot frames
        local gemsf = {};
        for i = 1, 3 do

            local gemf = CreateFrame("Frame", nil, new_itemf);

            gemf:SetSize(gem_icon_size, gem_icon_size);
            gemf:SetPoint(
                slotf.expand_point,
                gems_offset*slotf.expand_x_dir - 18*slotf.expand_y_dir + i*9*slotf.expand_y_dir,
                gems_offset*slotf.expand_y_dir + 18*math.abs(slotf.expand_x_dir) - i*9*math.abs(slotf.expand_x_dir)
            );

            gemf.bg = gemf:CreateTexture(nil, "BACKGROUND");
            gemf.bg:SetAllPoints(gemf);
            gemf.bg:SetTexture(plus_tex);
            --gemf.bg:SetAlpha(0.45);
            gemf.bg:SetDesaturated(true);

            gemf.icon = gemf:CreateTexture(nil, "ARTWORK");
            gemf.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92);
            gemf.icon:SetSize(gem_icon_size-2, gem_icon_size-2);
            --gemf.icon:SetAllPoints(gemf);
            gemf.icon:SetPoint("TOPLEFT", 1, -1);

            gemf.border = gemf:CreateTexture(nil, "OVERLAY");
            gemf.border:SetAllPoints(gemf);
            gemf.border:SetTexture("Interface\\PaperDoll\\UI-PaperDoll-Slot-Border");

            gemf.gem_item_id = 0;
            gemf:SetScript("OnEnter", function(self)
                if self.gem_item_id ~= 0 then
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                    GameTooltip:SetItemByID(self.gem_item_id);
                    GameTooltip:AddLine(" ");
                    GameTooltip:AddLine(L["Click to change gem"], 1.0, 0.2, 0.2);
                    GameTooltip:Show();
                else
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                    GameTooltip:SetText(L["Click to add gem"], 1.0, 0.2, 0.2);
                    GameTooltip:Show();
                end
            end);
            gemf:SetScript("OnLeave", function(self)
                GameTooltip:Hide();
            end);
            gemf:SetScript("OnReceiveDrag", plan_cursor_item);
            gemf:SetScript("OnMouseDown", function(self, btn)
                if plan_cursor_item() or btn ~= "LeftButton" then
                    return;
                end
                if not working_item_plan[self.slot_id] or not working_item_plan[self.slot_id].link then
                    return;
                end
                item_planner_gem_enchant_dropdown_open(self, "gem", self.gem_item_id, self.slot_id, self.gem_index);
            end);

            gemf.slot_id = slot_id;
            gemf.gem_index = i;
            gemsf[i] = gemf;
        end

        local f = new_itemf:CreateTexture(nil, "OVERLAY");
        f:SetTexture("Interface\\Buttons\\UI-CheckBox-Check");
        f:SetVertexColor(0, 1, 0, 1);
        f:SetSize(10, 10);
        f:SetPoint(
            slotf.expand_point,
            new_itemf,
            enchant_offset*slotf.expand_x_dir + 10*slotf.expand_y_dir,
            -10*math.abs(slotf.expand_x_dir) + enchant_offset*slotf.expand_y_dir
        );
        f.id = 0;

        f:SetScript("OnEnter", function(self)
            if self.id ~= 0 then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                GameTooltip:SetText(L["Socket match bonus"].." ("..self.id..")");
                GameTooltip:Show();
            end
        end);
        f:SetScript("OnLeave", function(self)
            GameTooltip:Hide();
        end);

        local gem_match_indicator = f;

        local enchantf = CreateFrame("Frame", nil, new_itemf);
        enchantf:SetSize(gem_icon_size, gem_icon_size);

        enchantf:SetPoint(
            slotf.expand_point,
            enchant_offset*slotf.expand_x_dir - 9*slotf.expand_y_dir,
            9*math.abs(slotf.expand_x_dir) + enchant_offset*slotf.expand_y_dir
        );

        enchantf.bg = enchantf:CreateTexture(nil, "BACKGROUND");
        enchantf.bg:SetAllPoints(enchantf);
        enchantf.bg:SetTexture(plus_tex);
        enchantf.bg:SetDesaturated(true);

        enchantf.icon = enchantf:CreateTexture(nil, "ARTWORK");
        enchantf.icon:SetTexture("Interface\\Icons\\Trade_Engraving");
        enchantf.icon:SetSize(gem_icon_size -2, gem_icon_size - 2);
        enchantf.icon:SetPoint("TOPLEFT", 1, -1);
        enchantf.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92);

        enchantf.border = enchantf:CreateTexture(nil, "OVERLAY");
        enchantf.border:SetAllPoints(enchantf);
        enchantf.border:SetTexture("Interface\\PaperDoll\\UI-PaperDoll-Slot-Border");

        enchantf.enchant_id = 0;
        enchantf:SetScript("OnEnter", function(self)
            if self.enchant_id ~= 0  then

                GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                local title = sc.enchant_id_to_lname[self.enchant_id];
                if title then
                    title = title.." ("..self.enchant_id..")";
                else
                    title = tostring(self.enchant_id);
                end

                GameTooltip:SetText(title);


                local spell_ids = sc.enchants[self.enchant_id];
                if spell_ids then
                    for _, spell_id in ipairs(spell_ids) do
                        if spell_id > 0 then
                            GameTooltip:AddLine(C_Spell.GetSpellName(spell_id).." ("..spell_id..")");
                        end
                    end
                end
                GameTooltip:AddLine(" ");
                GameTooltip:AddLine(L["Click to change enchant"], 1.0, 0.2, 0.2);
                GameTooltip:Show();

            else
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                GameTooltip:SetText(L["Click to add enchant"], 1.0, 0.2, 0.2);
                GameTooltip:Show();
            end
        end);
        enchantf:SetScript("OnLeave", function(self)
            GameTooltip:Hide();
        end);
        enchantf:SetScript("OnReceiveDrag", plan_cursor_item);
        enchantf:SetScript("OnMouseDown", function(self, btn)
            if plan_cursor_item() or btn ~= "LeftButton" then
                return;
            end
            if not working_item_plan[self.slot_id] or not working_item_plan[self.slot_id].link then
                return;
            end
            item_planner_gem_enchant_dropdown_open(self, "enchant", self.enchant_id, self.slot_id, nil);
        end);
        enchantf.slot_id = slot_id;

        local cancelf = CreateFrame("Button", nil, slotf, "UIPanelButtonTemplate");
        cancelf:SetScript("OnReceiveDrag", plan_cursor_item);
        cancelf:SetScript("OnClick", function(self)
            if working_item_plan[self.slot_id] then
                working_item_plan[self.slot_id] = nil;
            else
                -- add empty as to unequip old item with no replacement
                working_item_plan[self.slot_id] = {};
            end
            update_calculator_item_planner();
        end);

        local cancel_offset = -(cancel_size + cancel_gap);
        cancelf:SetPoint(pos.align_from, cancel_offset * slotf.expand_x_dir, cancel_offset * slotf.expand_y_dir);
        cancelf:SetSize(cancel_size, cancel_size);
        cancelf:SetText("x");
        local fontstr = cancelf:GetFontString();
        if fontstr then
            fontstr:ClearAllPoints();
            fontstr:SetPoint("CENTER", cancelf, "CENTER");
            fontstr:SetIgnoreParentAlpha(true);
            fontstr:SetMouseClickEnabled(false);
        end
        cancelf:SetFrameLevel(cancelf:GetFrameLevel() + 1);

        cancelf.slot_id = slot_id;

        pframe.items.slots[slot_id] = {
            old = slotf,
            arrow = arrowf,
            new = new_itemf,
            gems = gemsf,
            gems_match = gem_match_indicator,
            enchant = enchantf,
            cancel = cancelf,

        };
    end

    -- a panel behind each slot column and the weapons row
    -- slots in order down a column or along a row: a dark panel under them and a bordered cell around each slot;
    -- neighbouring cells overlap by the border's width, so a border between two slots is drawn once like the outer one
    local function slot_panel(slot_names, across)
        local frame_slots = pframe.items.slots;
        local slotfs = {};
        for k, name in ipairs(slot_names) do
            slotfs[k] = frame_slots[GetInventorySlotInfo(name)].old;
        end
        local panel = slot_cell(pframe.items, cell_fill);
        panel:SetFrameLevel(pframe.items:GetFrameLevel() + 1);
        panel:SetPoint("TOPLEFT", slotfs[1], "TOPLEFT", -panel_pad, panel_pad);
        panel:SetPoint("BOTTOMRIGHT", slotfs[#slotfs], "BOTTOMRIGHT", panel_pad, -panel_pad);
        for _, slotf in ipairs(slotfs) do
            local cell = slot_cell(panel, cell_edge);
            cell:SetPoint("TOPLEFT", slotf, "TOPLEFT", -panel_pad, panel_pad);
            cell:SetPoint("BOTTOMRIGHT", slotf, "BOTTOMRIGHT", panel_pad, -panel_pad);
        end
    end
    slot_panel({ "HeadSlot", "NeckSlot", "ShoulderSlot", "BackSlot", "ChestSlot", "ShirtSlot", "TabardSlot", "WristSlot" });
    slot_panel({ "HandsSlot", "WaistSlot", "LegsSlot", "FeetSlot", "Finger0Slot", "Finger1Slot", "Trinket0Slot", "Trinket1Slot" });
    slot_panel({ "MainHandSlot", "SecondaryHandSlot", "RangedSlot", "AmmoSlot" }, true);

    local handle_player_links = function(link)
        if __sc_frame:IsShown() and __sc_frame.calculator_frame:IsShown() then
            item_planner_add_slot(link);
            update_calculator_item_planner();
            __sc_frame.calculator_frame.items_tab:Click();
        end;
    end

    --

    -- ChatEdit_InsertLink only works on era client
    -- HandleModifiedItemClick seems to work on all clients,
    -- but other addon's shift clickables might only call ChatEdit_InsertLink
    --
    -- Workaround to use both without duplicate links
    local handle_modified_item_click_link;
    local chatedit_insertlink_link;

    hooksecurefunc("ChatEdit_InsertLink", function(link)
        if link and not is_secret(link) then
            if link ~= handle_modified_item_click_link then

                handle_player_links(link);
                chatedit_insertlink_link = link;
            else
                handle_modified_item_click_link = nil;
            end
        end
    end);

    hooksecurefunc("HandleModifiedItemClick", function(link)
        if link and not is_secret(link) then
            if link ~= chatedit_insertlink_link then

                handle_player_links(link);
                handle_modified_item_click_link = link;
            else
                chatedit_insertlink_link = nil;
            end
        end
    end);

    f_txt = pframe.items:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(GameFontNormalLarge);
    f_txt:SetPoint("TOP", 0, -130);
    f_txt:SetText(L["SHIFT click on any item\n to add to plan!"]);
    f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);
    pframe.items.item_add_tip = f_txt;


    local use_target_equipment;

    local same_target = function(self)
        local guid = UnitGUID("target");
        return not is_secret(guid) and guid == self.target_guid;
    end

    local target_item_data_received = function(_, success)
        local self = pframe.items.targets_item_btn;
        if success and same_target(self) then
            use_target_equipment(self);
        end
    end

    local target_items_retry = function()
        local self = pframe.items.targets_item_btn;
        self.retry_scheduled = false;
        if self.num_retries < 5 and same_target(self) then
            self.num_retries = self.num_retries + 1;
            use_target_equipment(self);
        end
    end

    use_target_equipment = function(self)
        local found_anything = false;
        local link_missing_when_cached = false;

        clear_table(working_item_plan);
        for slot in pairs(pframe.items.slots) do
            local link = GetInventoryItemLink("target", slot);
            local id = GetInventoryItemID("target", slot);
            if not link and id and request_item_data(id, target_item_data_received) then
                -- no load event will follow, the link may still come with the inspect data
                link_missing_when_cached = true;
            end
            if link then
                found_anything = true;

                working_item_plan[slot] = working_item_plan[slot] or {};
                if not write_item_info_from_link(working_item_plan[slot], link) then
                    working_item_plan[slot] = nil;
                end
            elseif GetInventoryItemLink("player", slot) then
                -- also equip empty slots
                working_item_plan[slot] = {};
            end
        end

        if link_missing_when_cached and not self.retry_scheduled then
            self.retry_scheduled = true;
            C_Timer.After(0.5, target_items_retry);
        end

        if found_anything then
            update_calculator_item_planner();
        end
    end


    f = pframe.items:CreateTexture(nil, "ARTWORK");
    f:SetColorTexture(0.5, 0.5, 0.5, 0.6);
    f:SetHeight(1);
    f:SetPoint("BOTTOMLEFT", 0, bottom_strip_height);
    f:SetPoint("BOTTOMRIGHT", 0, bottom_strip_height);

    -- the two buttons above the divider, either side of the weapons row and level with it
    local weapons_row_width = 4 * slot_size + 3 * slot_padding;
    local side_button_max_width = (pframe.items:GetWidth() - weapons_row_width) / 2 - 10;
    local side_button_y = weapons_row_y + (slot_size - 22) / 2;
    local function side_button(text)
        local btn = small_button(pframe.items, text);
        btn:SetWidth(math.min(side_button_max_width, btn:GetWidth()));
        return btn;
    end
    f = side_button(L["Clear all items"]);
    f:SetPoint("BOTTOMRIGHT", -4, side_button_y);
    f:SetScript("OnClick", function()
        clear_table(working_item_plan);
        update_calculator_item_planner();
    end);

    f = side_button(L["Use target's equipment"]);
    f:SetPoint("BOTTOMLEFT", 4, side_button_y);
    f:SetScript("OnClick", function(self)

        if not CheckInteractDistance("target", 1) or not CanInspect("target") then
            return;
        end
        self.target_guid = UnitGUID("target");
        if is_secret(self.target_guid) then
            self.target_guid = nil;
            return;
        end

        self.num_retries = 0;

        -- visible gear may already be known, the rest only arrives with the inspect
        use_target_equipment(self);
        self:RegisterEvent("INSPECT_READY");
        NotifyInspect("target");
    end);
    pframe.items.targets_item_btn = f;

    f:SetScript("OnEvent", function(self, e)
        if e == "INSPECT_READY" then
            self:UnregisterEvent("INSPECT_READY");
            if same_target(self) then
                use_target_equipment(self);
            end
        end
    end);

end

local function create_calculator_stats_subframe(pframe)

    local x_pad = 5;
    local f, f_txt;


    pframe.stats.y_offset = pframe.stats.y_offset - 10;

    -- NOTE: the keys here are important and serves as template for other manual style stat-changes
    pframe.stats.stat_fields = {
        int = {
            label_str = L["Intellect"]
        },
        spirit = {
            label_str = L["Spirit"]
        },
        str = {
            label_str = L["Strength"]
        },
        agi = {
            label_str = L["Agility"]
        },
        stam = {
            label_str = L["Stamina"]
        },
        armor = {
            label_str = L["Armor"]
        },
        dodge_rating = {
            label_str = L["Dodge"]
        },
        parry_rating = {
            label_str = L["Parry"]
        },
        defense_skill_rating = {
            label_str = L["Defense"]
        },
        sp = {
            label_str = L["Spell Power"]
        },
        sd = {
            label_str = L["Spell Damage"]
        },
        hp = {
            label_str = L["Healing Power"]
        },
        ap = {
            label_str = L["Melee Attack Power"]
        },
        rap = {
            label_str = L["Ranged Attack Power"]
        },
        weapon_skill = {
            label_str = L["All Weapon Skill"]
        },
        crit_rating = {
            label_str = L["Critical"]
        },
        hit_rating = {
            label_str = L["Hit"]
        },
        haste_rating = {
            label_str = L["Haste"]
        },
        mp5 = {
            label_str = L["MP5"]
        },
        armor_pen = {
            label_str = L["Armor Penetration"]
        },
        spell_pen = {
            label_str = client_matches(client_flags.forever) and L["Spell Piercing"] or L["Spell Penetration"]
        },
        expertise_rating = {
            label_str = L["Expertise"],
            clients = bit.bnot(bit.bor(client_flags.vanilla, client_flags.forever)),
        },
        extra_mana = {
            label_str = L["Extra mana"],
        },
        resilience_rating = {
            label_str = L["Resilience"],
            clients = bit.bnot(bit.bor(client_flags.vanilla, client_flags.forever)),
        },
    };

    local sections = {
        { col = 1, title = L["Attributes"], keys = { "str", "agi", "stam", "int", "spirit" } },
        { col = 1, title = L["Resources"],  keys = { "mp5", "extra_mana" } },
        { col = 1, title = L["Defense"],    keys = { "armor", "defense_skill_rating", "dodge_rating", "parry_rating",
                                                     "resilience_rating" } },
        { col = 2, title = L["Combat"],     keys = { "crit_rating", "hit_rating", "haste_rating", "expertise_rating" } },
        { col = 2, title = L["Physical"],   keys = { "ap", "rap", "weapon_skill", "armor_pen" } },
        { col = 2, title = L["Spells"],     keys = { "sp", "sd", "hp", "spell_pen" } },
    };
    local col_gap = 30;
    local col_w = math.floor((pframe.stats:GetWidth() - 2 * x_pad - col_gap) / 2);
    local box_w = 70;
    local row_h = 20;
    local col_y = { pframe.stats.y_offset, pframe.stats.y_offset };

    local comparison_stats_listing_order = {};
    local placement = {};
    for _, sec in ipairs(sections) do
        local col_x = x_pad + (sec.col - 1) * (col_w + col_gap);
        local title = pframe.stats:CreateFontString(nil, "OVERLAY");
        title:SetFontObject(GameFontNormal);
        title:SetTextColor(232.0/255, 225.0/255, 32.0/255);
        title:SetText(sec.title);
        title:SetPoint("TOPLEFT", col_x, col_y[sec.col]);
        col_y[sec.col] = col_y[sec.col] - 18;
        for _, k in ipairs(sec.keys) do
            local clients = pframe.stats.stat_fields[k].clients;
            if not clients or client_matches(clients) then
                table.insert(comparison_stats_listing_order, k);
                placement[k] = { x = col_x, y = col_y[sec.col] };
                col_y[sec.col] = col_y[sec.col] - row_h;
            else
                pframe.stats.stat_fields[k] = nil;
            end
        end
        col_y[sec.col] = col_y[sec.col] - 6;
    end

    local num_stats = #comparison_stats_listing_order;

    local max_y_offset_stats = math.min(col_y[1], col_y[2]);
    local i = 1;
    while i <= num_stats do

        local k = comparison_stats_listing_order[i];
        local v = pframe.stats.stat_fields[k];
        local pos = placement[k];

        v.label = pframe.stats:CreateFontString(nil, "OVERLAY");

        v.label:SetFontObject(font);
        v.label:SetPoint("TOPLEFT", pos.x + 8, pos.y - 4);
        v.label:SetWidth(col_w - box_w - 16);
        v.label:SetJustifyH("LEFT");
        v.label:SetWordWrap(false);
        v.label:SetText(v.label_str);
        v.label:SetTextColor(1, 1, 1);

        v.editbox = CreateFrame("EditBox", v.label_str.."editbox"..k, pframe.stats, "InputBoxTemplate");
        v.editbox:SetPoint("TOPRIGHT", pframe.stats, "TOPLEFT", pos.x + col_w, pos.y - 2);
        v.editbox:SetText("");
        v.editbox:SetAutoFocus(false);
        v.editbox:SetSize(box_w, 16);
        v.editbox.index = i;
        if sc.loadouts.manual_diff_in_pct(k) then
            local pct = v.editbox:CreateFontString(nil, "OVERLAY");
            pct:SetFontObject(font);
            pct:SetPoint("RIGHT", v.editbox, "RIGHT", -2, 0);
            pct:SetText("%");
            v.editbox:SetTextInsets(0, pct:GetStringWidth() + 4, 0, 0);
        end
        v.editbox:SetScript("OnTextChanged", function(self)

            if string.match(self:GetText(), "[^-+0123456789. ()]") ~= nil then
                self:ClearFocus();
                self:SetText("");
                self:SetFocus();
            else 
                --update_calc_list(true);
            end

            pframe.calculator_plan_changed = true;
            refresh_plan_state();
        end);

        v.editbox:SetScript("OnEnterPressed", function(self)

        	self:ClearFocus()
        end);

        v.editbox:SetScript("OnEscapePressed", function(self)
        	self:ClearFocus()
        end);

        v.editbox:SetScript("OnTabPressed", function(self)

            local next_index = 0;
            if IsShiftKeyDown() then
                next_index = 1 + ((self.index-2) %num_stats);
            else
                next_index = 1 + (self.index %num_stats);
            end
        	self:ClearFocus()
            pframe.stats.stat_fields[comparison_stats_listing_order[next_index]].editbox:SetFocus();
        end);

        i = i + 1;
    end

    max_y_offset_stats = max_y_offset_stats - 6;
    f = small_button(pframe.stats, L["Clear stats"]);
    f:SetScript("OnClick", function()

        for _, v in pairs(pframe.stats.stat_fields) do
            v.editbox:SetText("");
        end
        --update_calc_list(true);
    end);

    f:SetPoint("TOPRIGHT", pframe.stats, "TOPLEFT", x_pad + 2 * col_w + col_gap, max_y_offset_stats);

    if __spellcoda_test_all_data__ then
        for _, v in pairs(pframe.stats.stat_fields) do
            v.editbox:SetText("1");
        end
    end
end

local function create_calculator_talents_subframe(pframe)

    local x_pad = 5;
    local tf = pframe.talents;

    tf.y_offset = tf.y_offset - 6;

    local label = tf:CreateFontString(nil, "OVERLAY");
    label:SetFontObject(font);
    label:SetPoint("TOPLEFT", x_pad + 4, tf.y_offset);
    label:SetText(L["Live talents"]);

    tf.y_offset = tf.y_offset - 15;

    -- an edit box only so it can be copied, looks like plain text
    local f = CreateFrame("EditBox", nil, tf);
    f:SetPoint("TOPLEFT", x_pad + 25, tf.y_offset);
    f:SetSize(437, 15);
    f:SetAutoFocus(false);
    f:SetFontObject(GameFontHighlightSmall);
    f:SetTextColor(0.8, 0.8, 0.8);
    f:SetScript("OnTextChanged", function(self, user_input)
        if user_input then
            self:SetText(wowhead_talent_link(active_loadout().talents.code));
            self:HighlightText();
        end
    end);
    f:SetScript("OnEditFocusGained", function(self)
        self:HighlightText();
    end);
    f:SetScript("OnEditFocusLost", function(self)
        self:HighlightText(0, 0);
        self:SetCursorPosition(0);
    end);
    f:SetScript("OnEnterPressed", f.ClearFocus);
    f:SetScript("OnEscapePressed", f.ClearFocus);
    f:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT");
        GameTooltip:SetText(L["Click, then Ctrl+C to copy"], 1, 1, 1);
        GameTooltip:Show();
    end);
    f:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);
    tf.live_editbox = f;

    tf.y_offset = tf.y_offset - 17;

    f = CreateFrame("CheckButton", "__sc_frame_calculator_talents_custom_talents_chk", tf, "ChatConfigCheckButtonTemplate");
    f:SetPoint("TOPLEFT", x_pad, tf.y_offset);

    getglobal(f:GetName()..'Text'):SetText(L["Use custom talents"]);
    getglobal(f:GetName()).tooltip =
        L["Accepts a valid wowhead talents link. Its talents & glyphs are used instead of your active ones."];
    f:SetScript("OnClick", function(self)

        working_talents.use_custom = self:GetChecked();
        update_talents_frame();
    end);
    tf.custom_talents_chk = f;

    f = CreateFrame("Button", nil, tf, "UIPanelButtonTemplate");
    f:SetHeight(20);
    f:SetNormalFontObject(GameFontNormalSmall);
    f:SetHighlightFontObject(GameFontHighlightSmall);
    f:SetText(L["Load live talents"]);
    f:SetWidth(math.ceil(f:GetFontString():GetStringWidth()) + 24);
    f:SetPoint("TOPRIGHT", tf, "TOPLEFT", x_pad + 25 + 437, tf.y_offset - 2);
    f:SetScript("OnClick", function()
        working_talents.custom_code = active_loadout().talents.code;
        update_talents_frame();
    end);

    tf.y_offset = tf.y_offset - 24;

    f = CreateFrame("EditBox", nil, tf, "InputBoxTemplate");
    f:SetPoint("TOPLEFT", x_pad+25, tf.y_offset);
    f:SetSize(437, 15);
    f:SetAutoFocus(false);
    editbox_config(f, function(self)

        pframe.calculator_plan_changed = true;
        sc.core.talents_update_needed = true;
        sc.core.equipment_update_needed = true;
        local txt = self:GetText();

        if txt ~= "" then
            working_talents.custom_code = wowhead_talent_code_from_url(txt);
        end
        tf.talent_editbox:SetText(wowhead_talent_link(working_talents.custom_code));
        tf.talent_editbox:SetAlpha(working_talents.use_custom and 1.0 or 0.4);
        if not working_talents.use_custom then
            tf.talent_editbox:SetCursorPosition(0);
        end
        update_talent_picker();
        refresh_plan_state();
        self:ClearFocus();
    end);

    tf.talent_editbox = f;

    tf.y_offset = tf.y_offset - 19;
    tf.picker_y = tf.y_offset;

    f = bottom_right_button(tf, L["Clear talents"]);
    f:SetScript("OnClick", function()
        working_talents.custom_code = default_talents_plan.custom_code;
        tf.talent_editbox:SetText(wowhead_talent_link(working_talents.custom_code));
    end);

    -- the level and live talents may have changed on another tab, on_show only runs on a subtab click
    tf:HookScript("OnShow", function()
        tf.live_editbox:SetText(wowhead_talent_link(active_loadout().talents.code));
        tf.live_editbox:SetCursorPosition(0);
        update_talent_picker();
    end);
end

-- bf (a subframe) holds the instance: buffs_cfg(), list_enabled(), list_height, name_prefix, legend_y_offset,
-- optional on_update() and lname_to_id
local function create_buffs_list(bf)

    local f, f_txt;

    f_txt = bf:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(font);
    f_txt:SetPoint("TOPRIGHT", 0, bf.legend_y_offset);
    f_txt:SetText(
        "|cFF9CD6DE"..L["Left click"]..":|r "..L["(De)select"].."\n"..
        "|cFF9CD6DE"..L["Right click"]..":|r "..L["+1 stack"].."\n"..
        "|cFF9CD6DE"..L["Middle click"]..":|r "..L["-1 stack"].."\n"
    );
    f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);

    bf.views = {
        {side = "lhs", cfg_key = "player_buffs", buffs = buffs, filtered = {}},
        {side = "rhs", cfg_key = "target_buffs", buffs = target_buffs, filtered = {}},
    };

    local filter_buffs = function(search_txt, only_selected, categories_mask)

        local num = tonumber(search_txt);
        local cfg = bf.buffs_cfg();
        for _, view in ipairs(bf.views) do
            view.filtered = {};
            local config_buffs = cfg[view.cfg_key];
            for k, v in ipairs(view.buffs) do
                local search_match =
                    search_txt == "" or
                        (v.lname and string.find(string.lower(v.lname), string.lower(search_txt)) or
                            (num and num == v.id));
                if search_match and
                    bit.band(categories_mask, bit.lshift(1, v.cat)) ~= 0 and
                    (not only_selected or config_buffs[v.id]) then

                    table.insert(view.filtered, k);
                end
            end
        end

        for _, view in ipairs(bf.views) do
            bf[view.side].slider:SetMinMaxValues(1, max(1, #view.filtered - math.floor(bf[view.side].num_buffs_can_fit/2)));
        end

        update_buffs_frame(bf);
    end;
    bf.refresh = function()
        filter_buffs(bf.search:GetText(), bf.show_only_selected, bf.category_filters_mask);
    end;

    f = CreateFrame("EditBox", bf.name_prefix.."search", bf, "InputBoxTemplate");
    f:SetPoint("TOPLEFT", 8, bf.y_offset);
    f:SetSize(160, 15);
    f:SetAutoFocus(false);
    f:SetScript("OnTextChanged", function(self)
        local txt = self:GetText();
        if txt == "" then
            bf.search_empty_label:Show();
            for _, view in ipairs(bf.views) do
                for k, _ in ipairs(view.buffs) do
                    view.filtered[k] = k;
                end
            end
        else
            bf.search_empty_label:Hide();
        end
        bf.refresh();
    end);
    bf.search = f;

    f = bf:CreateFontString(nil, "OVERLAY");
    f:SetFontObject(font);
    f:SetText(L["Search name or ID"]);
    f:SetPoint("LEFT", bf.search, 5, 0);
    bf.search_empty_label = f;

    bf.show_only_selected = false;
    bf.category_filters_mask = bit.bnot(0);
    local categories_display_options = {
        { id = "class",     lname = L["Class"]},
        { id = "player",    lname = L["Player"]},
        { id = "enchant",   lname = L["Enchant"]},
        { id = "hostile",   lname = L["Hostile"]},
        { id = "friendly",  lname = L["Friendly"]},
    };

    f = CreateFrame("CheckButton", nil, bf, "ChatConfigCheckButtonTemplate");
    f:SetPoint("LEFT", bf.search, "RIGHT", 5, 0);
    f.Text:SetText("Only show selected auras");

    f:SetScript("OnClick", function(self)
        bf.show_only_selected = self:GetChecked();
        bf.refresh();
    end);


    bf.y_offset = bf.y_offset - 18;

    bf.fadeable_checkboxes = {f};

    local x_offset = 5;
    for k, v in ipairs(categories_display_options) do
        local f = CreateFrame("CheckButton", nil, bf, "ChatConfigCheckButtonTemplate");
        f.Text:SetText(v.lname);
        local color = buff_categories_colors[buff_category[v.id]];
        f.Text:SetTextColor(color[1], color[2], color[3]);
        f:SetPoint("TOPLEFT", x_offset, bf.y_offset);

        local w = f.Text:GetStringWidth() or 0;
        x_offset = x_offset + w + 30;
        f:SetChecked(true);
        f:SetHitRectInsets(0, -w, 0, 0);

        f:SetScript("OnClick", function(self)
            if self:GetChecked() then
                bf.category_filters_mask =
                    bit.bor(
                        bf.category_filters_mask,
                        bit.lshift(1, buff_category[v.id])
                    );
            else
                bf.category_filters_mask =
                    bit.band(
                        bf.category_filters_mask,
                        bit.bnot(bit.lshift(1, buff_category[v.id]))
                    );
            end
            bf.refresh();
        end);

        bf.fadeable_checkboxes[#bf.fadeable_checkboxes + 1] = f;
    end

    bf.y_offset = bf.y_offset - 18;

    for view_idx, view in ipairs(bf.views) do

        -- init without any filter, 1 to 1
        for k, _ in ipairs(view.buffs) do
            view.filtered[k] = k;
        end

        local y_offset = bf.y_offset;

        local h = bf.list_height;
        f = CreateFrame("ScrollFrame", nil, bf);
        f:SetWidth(235);
        f:SetHeight(h);
        f:SetPoint("TOPLEFT", bf, 240*(view_idx-1), y_offset);
        bf[view.side] = {}
        bf[view.side].frame = f;

        f = CreateFrame("ScrollFrame", nil, bf[view.side].frame);
        f:SetWidth(235);
        f:SetHeight(h-50);
        f:SetPoint("TOPLEFT", bf[view.side].frame, 0, -35);
        bf[view.side].buffs_list_frame = f;

        bf[view.side].buffs = {};
        bf[view.side].buffs_num = 0;

        y_offset = -5;

        f = bf[view.side].frame:CreateFontString(nil, "OVERLAY");
        f:SetFontObject(GameFontNormal);
        local fp, _, flags = f:GetFont();
        f:SetFont(fp, 17, flags);
        if (view_idx == 1) then
            f:SetText(L["Player auras"]);
        else
            f:SetText(L["Subject auras"]);
        end
        f:SetPoint("TOPLEFT", 5, y_offset);

        y_offset = y_offset - 15;
        f = CreateFrame("CheckButton", bf.name_prefix.."check_all_"..view.side, bf[view.side].frame, "ChatConfigCheckButtonTemplate");
        f:SetPoint("TOPLEFT", 20, y_offset);
        getglobal(f:GetName() .. 'Text'):SetText(L["Select all/none"]);
        getglobal(f:GetName() .. 'Text'):SetTextColor(1, 0, 0);

        f:SetScript("OnClick", function(self)
            sc.loadouts.force_update = true;

            local cfg = bf.buffs_cfg();
            if self:GetChecked() then
                for _, v in ipairs(view.buffs) do
                    cfg[view.cfg_key][v.id] = 1;
                    if bf.lname_to_id then
                        bf.lname_to_id[C_Spell.GetSpellName(v.id)] = v.id;
                    end
                end
            else
                cfg[view.cfg_key] = {};
            end
            if bf.cfg_changed then
                bf.cfg_changed();
            end

            bf.refresh();
        end);
        bf[view.side].select_all_buffs_checkbutton = f;

        -- named, the template anchors its Middle texture by "$parentTop" which otherwise collides between sliders
        f = CreateFrame("Slider", bf.name_prefix.."slider_"..view.side, bf[view.side].buffs_list_frame, "UIPanelScrollBarTrimTemplate");
        f:SetOrientation('VERTICAL');
        f:SetPoint("RIGHT", bf[view.side].buffs_list_frame, "RIGHT", 0, 2);
        f:SetHeight(bf[view.side].buffs_list_frame:GetHeight()-30);
        bf[view.side].num_buffs_can_fit =
            math.floor(bf[view.side].buffs_list_frame:GetHeight()/15);
        f:SetMinMaxValues( 1, max(1, #view.filtered - math.floor(bf[view.side].num_buffs_can_fit/2)));
        f:SetValue(1);
        f:SetValueStep(1);
        f:SetScript("OnValueChanged", function(self, val)
            update_buffs_frame(bf);
        end);

        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(f);
        bg:SetColorTexture(0, 0, 0, 0.5);

        bf[view.side].slider = f;

        bf[view.side].buffs_list_frame:SetScript("OnMouseWheel", function(self, dir)
            local min_val, max_val = bf[view.side].slider:GetMinMaxValues();
            local val = bf[view.side].slider:GetValue();
            if val - dir >= min_val and val - dir <= max_val then
                bf[view.side].slider:SetValue(val - dir);
                update_buffs_frame(bf);
            end
        end);


        y_offset = 0;
        for i = 1, bf[view.side].num_buffs_can_fit do
            bf[view.side].buffs[i] = {};

            local checkbtn = CreateFrame("CheckButton", bf.name_prefix.."checkbutton"..view.side..i, bf[view.side].buffs_list_frame, "ChatConfigCheckButtonTemplate");
            checkbtn.side = view.side;
            checkbtn:SetScript("OnMouseDown", function(self, btn)

                sc.loadouts.force_update = true;
                local config_buffs = bf.buffs_cfg()[view.cfg_key];
                if btn == "LeftButton" then
                    if not config_buffs[self.buff_id] then
                        config_buffs[self.buff_id] = 1;
                        if bf.lname_to_id then
                            bf.lname_to_id[C_Spell.GetSpellName(self.buff_id)] = self.buff_id;
                        end
                    else
                        config_buffs[self.buff_id] = nil;
                        if bf.lname_to_id then
                            bf.lname_to_id[C_Spell.GetSpellName(self.buff_id)] = nil;
                        end
                    end
                elseif btn == "MiddleButton" then
                    if config_buffs[self.buff_id] then
                        config_buffs[self.buff_id] = math.max(1, config_buffs[self.buff_id] - 1);
                    end
                elseif btn == "RightButton" then
                    if config_buffs[self.buff_id] then
                        config_buffs[self.buff_id] = config_buffs[self.buff_id] + 1;
                    end
                end
                self.__stacks_str:SetText(tostring(config_buffs[self.buff_id] or 0));
                if bf.cfg_changed then
                    bf.cfg_changed();
                end

                bf.refresh();
            end);
            local icon = CreateFrame("Frame", bf.name_prefix.."icon"..view.side..i, bf[view.side].buffs_list_frame);
            icon:SetSize(15, 15);
            local tex = icon:CreateTexture(nil);
            icon.tex = tex;
            tex:SetAllPoints(icon);

            checkbtn:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT");
                GameTooltip:SetSpellByID(self.buff_id);
                GameTooltip:Show();
            end);
            checkbtn:SetScript("OnLeave", function()
                GameTooltip:Hide();
            end);

            local stacks_str = icon:CreateFontString(nil, "OVERLAY");
            stacks_str:SetFontObject(font);
            stacks_str:SetPoint("BOTTOMRIGHT", 0, 0);
            checkbtn.__stacks_str = stacks_str;

            checkbtn:SetPoint("TOPLEFT", 20, y_offset);
            icon:SetPoint("TOPLEFT", 5, y_offset -4);
            y_offset = y_offset - 15;

            bf[view.side].buffs[i].checkbutton = checkbtn;
            bf[view.side].buffs[i].icon = icon;
        end
    end
end

local function create_sw_ui_calculator_frame(pframe)

    pframe.calculator_plan_changed = true;

    pframe:HookScript("OnHide", function()
        sc.loadouts.force_update = true;
        sc.core.deactivate_tooltip_refresh();
    end);

    local f, f_txt;
    pframe.y_offset = pframe.y_offset - 5;

    f_txt = pframe:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(GameFontNormal);
    f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset);
    f_txt:SetText(L["While this tab is open, ability overlay & tooltips reflect the change below"]);
    f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);

    pframe.y_offset = pframe.y_offset - 22;

    -- plan row: everything above the subtabs is about the whole plan
    f_txt = pframe:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(GameFontNormal);
    f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset - 9);
    f_txt:SetText(L["Plan:"]);
    f_txt:SetTextColor(1.0, 1.0, 1.0);
    local plan_label = f_txt;

    local function plan_button(text)
        local btn = CreateFrame("Button", nil, pframe, "UIPanelButtonTemplate");
        btn:SetHeight(22);
        btn:SetText(text);
        btn:SetWidth(math.max(50, math.ceil(btn:GetFontString():GetStringWidth()) + 20));
        return btn;
    end

    -- Save and Delete act on the selected plan and follow the dropdown, the name box and Save as sit at the right edge
    f = plan_button(L["Save as"]);
    f:SetPoint("TOPRIGHT", 0, pframe.y_offset - 4);
    f:SetScript("OnClick", function()
        local plan_name = pframe.new_plan_name_editbox:GetText();
        if plan_name ~= "" then
            working_name = plan_name;
            save_calculator_plan(plan_name);
            pframe.new_plan_name_editbox:SetText("");
        end
    end);
    f:Disable();
    pframe.save_plan_as_btn = f;

    f = CreateFrame("EditBox", nil, pframe, "InputBoxTemplate");
    f:SetPoint("RIGHT", pframe.save_plan_as_btn, "LEFT", -8, 0);
    f:SetSize(90, 15);
    f:SetAutoFocus(false);
    f:SetScript("OnTextChanged", function(self)
        local txt = self:GetText();
        if txt == "" then
            pframe.plan_name_empty:Show();
            pframe.save_plan_as_btn:Disable();
        else
            pframe.plan_name_empty:Hide();
            pframe.save_plan_as_btn:Enable();
        end
    end);
    pframe.new_plan_name_editbox = f;

    f = pframe:CreateFontString(nil, "OVERLAY");
    f:SetFontObject(font);
    f:SetText(L["New plan name"]);
    f:SetPoint("LEFT", pframe.new_plan_name_editbox, 5, 0);
    pframe.plan_name_empty = f;

    f = plan_button(L["Save"]);
    f:SetScript("OnClick", function()
        save_calculator_plan(working_name);
    end);
    pframe.save_plan_btn = f;

    f = plan_button(L["Delete"]);
    f:SetScript("OnClick", function()
        local plan_name = working_name;
        if plan_name == "" then
            return;
        end
        confirm(string.format(L["Delete plan %s?"], plan_name), DELETE, function()
            __sc_p_char.calculator_saves[plan_name] = nil;
            if working_name == plan_name then
                working_name = "";
            end
            pframe.plan_dd.init_func();
        end);
    end);
    pframe.delete_plan_btn = f;

    -- the dropdown gets the width the buttons leave, its art reaches about 45 beyond the set width
    local buttons_width = pframe.save_plan_btn:GetWidth() + 4 + pframe.delete_plan_btn:GetWidth() + 24 +
        pframe.new_plan_name_editbox:GetWidth() + 8 + pframe.save_plan_as_btn:GetWidth();
    local plan_dd_width = math.max(60, math.min(120,
        pframe:GetWidth() - buttons_width - plan_label:GetStringWidth() - 55));

    pframe.plan_dd = libDD:Create_UIDropDownMenu(nil, pframe);
    pframe.plan_dd:SetPoint("LEFT", plan_label, "RIGHT", -5, -3);
    -- the dropdown frame ends about 12 past its art
    pframe.save_plan_btn:SetPoint("LEFT", pframe.plan_dd, "RIGHT", -12, 3);
    pframe.delete_plan_btn:SetPoint("LEFT", pframe.save_plan_btn, "RIGHT", 4, 0);

    -- a line centered between the two groups, the name box art starts 5 left of the box
    local separator = CreateFrame("Frame", nil, pframe);
    separator:SetPoint("LEFT", pframe.delete_plan_btn, "RIGHT");
    separator:SetPoint("RIGHT", pframe.new_plan_name_editbox, "LEFT", -5, 0);
    separator:SetHeight(22);
    f = separator:CreateTexture(nil, "ARTWORK");
    f:SetColorTexture(0.5, 0.5, 0.5, 0.6);
    f:SetSize(1, 22);
    f:SetPoint("CENTER");
    pframe.plan_dd.init_func = function()
        libDD:UIDropDownMenu_Initialize(pframe.plan_dd, function()

            libDD:UIDropDownMenu_SetWidth(pframe.plan_dd, plan_dd_width);
            libDD:UIDropDownMenu_SetText(pframe.plan_dd, plan_dd_text());

            for name, plan in pairs(__sc_p_char.calculator_saves) do

                libDD:UIDropDownMenu_AddButton({
                    text = name,
                    checked = name == working_name,
                    func = function()

                        load_calculator_plan(plan);
                        working_name = name;
                        pframe.plan_dd.init_func();
                        update_calculator_item_planner();
                        -- Texture may be unavailable when loaded cold
                        -- Try again in 1 second
                        C_Timer.After(1.0, update_calculator_item_planner);
                    end
                });
            end
        end);
        refresh_plan_state();
    end;
    pframe.plan_dd.init_func();

    pframe.y_offset = pframe.y_offset - 32;
    make_divider(pframe);
    pframe.y_offset = pframe.y_offset - 8;

    pframe.diffs_txt = "";

    local function stats_txt(effects)
        return effects and (stats_format(active_loadout(), effects));
    end
    local function sheet_rows()
        if not pframe.stats_effects then
            return {};
        end
        return stats_sheet(active_loadout(), pframe.stats_effects, pframe.stats_effects_diffed);
    end
    -- the tooltip takes no mouse input: the wheel over the box moves a window of rows, the bar only shows where it is
    -- as many rows as the screen holds: line height is the font size plus the tooltip's 2 px line spacing
    local function box_tooltip_line_height(font_obj, fallback)
        local _, size = font_obj and font_obj:GetFont();
        return (size or fallback) + 2;
    end
    local function box_tooltip_rows_fitting(n_hint_lines)
        local screen = UIParent:GetHeight() * UIParent:GetEffectiveScale() / GameTooltip:GetEffectiveScale();
        local row_h = box_tooltip_line_height(GameTooltipText, 12);
        local fixed = 40 + box_tooltip_line_height(GameTooltipHeaderText, 14) + (n_hint_lines + 1) * row_h;
        return math.max(10, math.floor((screen - fixed) / row_h));
    end
    local scroll_bar = CreateFrame("Frame", nil, GameTooltip);
    scroll_bar:SetPoint("TOPRIGHT", -4, -6);
    scroll_bar:SetPoint("BOTTOMRIGHT", -4, 6);
    scroll_bar:SetWidth(3);
    scroll_bar:Hide();
    local scroll_track = scroll_bar:CreateTexture(nil, "OVERLAY");
    scroll_track:SetAllPoints();
    scroll_track:SetColorTexture(1, 1, 1, 0.15);
    local scroll_thumb = scroll_bar:CreateTexture(nil, "OVERLAY", nil, 1);
    scroll_thumb:SetColorTexture(1, 0.82, 0, 0.9);
    scroll_thumb:SetWidth(3);
    local function place_scroll_thumb()
        local s = scroll_bar.window;
        local h = scroll_bar:GetHeight();
        if not s or is_secret(h) or h <= 0 then
            return;
        end
        scroll_thumb:ClearAllPoints();
        scroll_thumb:SetPoint("TOP", scroll_bar, "TOP", 0, -h * (s.first - 1) / s.total);
        scroll_thumb:SetHeight(math.max(4, h * s.rows / s.total));
    end
    scroll_bar:SetScript("OnSizeChanged", place_scroll_thumb);
    -- row stripes, anchored to the line's left and right texts so no width is measured
    local stripes = {};
    local function stripe_line(k, line)
        local t = stripes[k];
        if not t then
            t = GameTooltip:CreateTexture(nil, "BORDER");
            t:SetColorTexture(1, 1, 1, 0.06);
            stripes[k] = t;
        end
        t:ClearAllPoints();
        t:SetPoint("TOPLEFT", _G["GameTooltipTextLeft"..line], "TOPLEFT", -3, 1);
        t:SetPoint("BOTTOMRIGHT", _G["GameTooltipTextRight"..line], "BOTTOMRIGHT", 3, -1);
        t:Show();
    end
    local function hide_box_tooltip_extras()
        scroll_bar:Hide();
        for _, t in ipairs(stripes) do
            t:Hide();
        end
    end
    GameTooltip:HookScript("OnTooltipCleared", hide_box_tooltip_extras);
    GameTooltip:HookScript("OnHide", hide_box_tooltip_extras);

    -- rows: { text, r, g, b } or { left = text, right = text, extras = greyed name }
    -- the plan's counted enchant, gem and set bonus changes, "" when none or not shown
    local function plan_included_changes()
        if not config.settings.tooltip_item_included_changes then
            return "";
        end
        return item_cmp_included_changes_str(sc.loadouts.diffed_item_changes(), 0);
    end
    local function included_changes_row(rows)
        local included = plan_included_changes();
        if included ~= "" then
            rows[#rows + 1] = { included };
        end
    end
    local function with_included_changes(text)
        local included = plan_included_changes();
        if included ~= "" then
            return included.."\n"..(text or "");
        end
        return text;
    end
    local function text_rows(rows, text)
        if not text then
            return;
        end
        text = string.gsub(text, "\n$", "");
        for line in string.gmatch(text.."\n", "(.-)\n") do
            rows[#rows + 1] = { line };
        end
    end
    local function box_tooltip_hint(text, scrolls, shortened)
        GameTooltip:AddLine(text, 0.7, 0.7, 0.7);
        if scrolls then
            GameTooltip:AddLine(L["Mouse wheel: scroll"], 0.7, 0.7, 0.7);
        end
        if shortened then
            GameTooltip:AddLine(L["Hold ALT: show all spells"], 0.7, 0.7, 0.7);
        end
        GameTooltip:AddLine("|TInterface\\Buttons\\WHITE8X8:1:160:0:0:8:8:0:8:0:8:110:110:110|t");
    end
    local function box_tooltip_body(owner, hint, rows, shortened)
        local total = #rows;
        local hint_lines = shortened and 2 or 1;
        local max_rows = box_tooltip_rows_fitting(hint_lines);
        local scrolls = total > max_rows;
        if scrolls then
            max_rows = box_tooltip_rows_fitting(hint_lines + 1);
        end
        box_tooltip_hint(hint, scrolls, shortened);
        local first, last = 1, total;
        if scrolls then
            first = math.max(1, math.min(owner.scroll_row or 1, total - max_rows + 1));
            last = first + max_rows - 1;
        end
        owner.scroll_row = first;
        local striped, nth = {}, 0;
        for i = first, last do
            local r = rows[i];
            if r.left then
                if r.extras then
                    GameTooltip:AddDoubleLine(r.left, r.right, 0.71, 0.69, 0.61, 1, 1, 1);
                else
                    GameTooltip:AddDoubleLine(r.left, r.right, 1, 0.82, 0, 1, 1, 1);
                end
                nth = nth + 1;
                if nth % 2 == 0 then
                    striped[#striped + 1] = GameTooltip:NumLines();
                end
            else
                GameTooltip:AddLine(r[1], r[2], r[3], r[4]);
                nth = 0;
            end
        end
        GameTooltip:Show();
        for k, line in ipairs(striped) do
            stripe_line(k, line);
        end
        if scrolls then
            scroll_bar.window = { first = first, total = total, rows = max_rows };
            scroll_bar:Show();
            place_scroll_thumb();
        end
    end
    local function scroll_on_wheel(box)
        box:EnableMouseWheel(true);
        box:SetScript("OnMouseWheel", function(self, delta)
            self.scroll_row = math.max(1, (self.scroll_row or 1) - 3 * delta);
            self:GetScript("OnEnter")(self);
        end);
        box:HookScript("OnLeave", function(self)
            self.scroll_row = nil;
        end);
        -- the shown tooltip calls its owner's UpdateTooltip every 0.2 s: redrawn when ALT changed
        box.UpdateTooltip = function(self)
            if IsAltKeyDown() ~= self.tooltip_alt then
                self:GetScript("OnEnter")(self);
            end
        end;
    end
    local function sheet_tooltip(owner)
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT");
        owner.tooltip_alt = IsAltKeyDown();
        local shortened = false;
        local rows = {};
        included_changes_row(rows);
        if config.settings.general_calc_stats_raw_dump then
            GameTooltip:SetText(L["Sheet"]);
            rows[#rows + 1] = { L["Before"], 1, 1, 1 };
            text_rows(rows, stats_txt(pframe.stats_effects));
            rows[#rows + 1] = { " " };
            rows[#rows + 1] = { L["After"], 1, 1, 1 };
            text_rows(rows, stats_txt(pframe.stats_effects_diffed));
        else
            GameTooltip:SetText(L["Character sheet"]);
            for _, r in ipairs(sheet_rows()) do
                if r.header then
                    rows[#rows + 1] = { r.header, 1, 1, 1 };
                else
                    if r.short_left and not owner.tooltip_alt then
                        shortened = true;
                    end
                    rows[#rows + 1] = { left = (not owner.tooltip_alt and r.short_left) or r.left, right = r.right,
                                        extras = r.extras };
                end
            end
        end
        box_tooltip_body(owner, L["Right click: Choose stat lines"], rows, shortened);
    end
    local function sheet_dump()
        if config.settings.general_calc_stats_raw_dump then
            dump_text(L["Sheet"], with_included_changes(L["Before"]..":\n"..(stats_txt(pframe.stats_effects) or "")..
                "\n"..L["After"]..":\n"..(stats_txt(pframe.stats_effects_diffed) or "")), 300, 400);
        else
            dump_text(L["Character sheet"], with_included_changes(sheet_text(sheet_rows())), 300, 400);
        end
    end

    local arrow_tex_path = "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up";
    local box_spacing = 5;
    local flow_arrow_size = 20;
    local flow_arrow_space = flow_arrow_size + 2 * box_spacing;
    local end_box_width = 90;
    local changes_label = pframe:CreateFontString(nil, "OVERLAY");
    changes_label:SetFontObject(GameFontNormal);
    local fp, _, flags = changes_label:GetFont();
    changes_label:SetFont(fp, 15, flags);
    changes_label:SetTextColor(232.0/255, 225.0/255, 32.0/255);
    changes_label:SetText(L["Changes"]);
    changes_label:SetPoint("LEFT", pframe, "TOPLEFT", 2, pframe.y_offset - 15);
    local label_width = math.ceil(changes_label:GetStringWidth()) + 2 + 2 * box_spacing;
    local sheet_gap = 16;
    local change_box_width = math.floor(
        (pframe:GetWidth() - label_width - end_box_width - flow_arrow_space - sheet_gap) / 2);
    local box_x = label_width;
    local function flow_arrow()
        local arrow = pframe:CreateTexture(nil, "ARTWORK");
        arrow:SetTexture(arrow_tex_path);
        arrow:SetTexCoord(0.3, 0.7, 0.3, 0.7);
        arrow:SetSize(flow_arrow_size, flow_arrow_size);
        arrow:SetPoint("TOPLEFT", box_x + box_spacing, pframe.y_offset - (30 - flow_arrow_size) / 2);
        add_arrow_flash(arrow, pframe, arrow_tex_path, 0);
        box_x = box_x + flow_arrow_space;
        return arrow;
    end
    local function result_box(text, width)
        local box = CreateFrame("Frame", nil, pframe, "BackdropTemplate");
        box:SetSize(width, 30);
        box:SetPoint("TOPLEFT", box_x, pframe.y_offset);
        box_x = box_x + width;
        box:EnableMouse(true);
        box:SetScript("OnLeave", function()
            GameTooltip:Hide();
        end);
        box:SetBackdrop({
            bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
            edgeFile = "Interface\\ChatFrame\\ChatFrameBackground",
            edgeSize = 2; -- thickness of the border
        });
        box:SetBackdropColor(0.2, 0.2, 0.2, 0.8);
        box:SetBackdropBorderColor(1, 0.8, 0, 1);

        local fstr = box:CreateFontString(nil, "OVERLAY");
        fstr:SetFontObject(GameFontNormal);
        local fp, _, flags = fstr:GetFont();
        fstr:SetFont(fp, 15, flags);
        fstr:SetPoint("CENTER");
        fstr:SetText(text);
        box.fontstr = fstr;

        local arrow = box:CreateTexture(nil, "ARTWORK");
        arrow:SetTexture(arrow_tex_path);
        arrow:SetPoint("BOTTOMRIGHT", -2, 2);
        arrow:SetTexCoord(0.3, 0.7, 0.3, 0.7);
        arrow:SetSize(8, 8);
        arrow:SetRotation(-3.14592/4);

        -- box.flash(): a gold glow over the box, for a result that just changed
        local glow = box:CreateTexture(nil, "OVERLAY");
        glow:SetAllPoints(box);
        glow:SetColorTexture(1, 0.8, 0, 1);
        box.flash = add_flash(glow, 0.4);
        return box;
    end

    local spells_area = result_box(L["Spells"], change_box_width);
    spells_area:SetScript("OnEnter", function(self)
        self.tooltip_mod = sc.core.key_mod_flags();
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(L["Spells"]);
        box_tooltip_hint(L["Right click: Edit compared spells"]);
        write_plan_spells_tooltip(GameTooltip, self.tooltip_mod);
        GameTooltip:Show();
    end);
    -- the shown tooltip calls its owner's UpdateTooltip every 0.2 s: redrawn when a modifier key changed,
    -- update_calc_list redraws it when the numbers change
    spells_area.UpdateTooltip = function(self)
        if sc.core.key_mod_flags() ~= self.tooltip_mod then
            self:GetScript("OnEnter")(self);
        end
    end;
    spells_area:SetScript("OnMouseDown", function(self, button)
        if button == "RightButton" then
            open_compared_spells_list();
            return;
        end
        dump_text(
            L["Spells"],
            plan_spells_text(sc.core.key_mod_flags()),
            400,
            400
        );
    end);
    local edit_list_button = CreateFrame("Button", nil, spells_area);
    edit_list_button:SetSize(11, 11);
    edit_list_button:SetPoint("TOPRIGHT", -3, -3);
    -- the counts grow the text towards the button
    spells_area.fontstr:SetPoint("CENTER", -6, 0);
    edit_list_button:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton");
    edit_list_button:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton", "ADD");
    edit_list_button:GetHighlightTexture():SetAlpha(0.5);
    edit_list_button:SetScript("OnClick", function()
        open_compared_spells_list();
    end);
    edit_list_button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(L["Edit compared spells list"]);
        GameTooltip:AddLine(L["Tooltip"].." -> "..L["Items"], 0.6, 0.6, 0.6);
        GameTooltip:Show();
    end);
    edit_list_button:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);
    pframe.spells_area = spells_area;
    pframe.spells_fontstr = spells_area.fontstr;

    box_x = box_x + box_spacing;
    local diffs_area = result_box(L["Stats"], change_box_width);
    diffs_area:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");

        GameTooltip:SetText(L["Changes"]);
        self.tooltip_alt = IsAltKeyDown();
        local shortened = pframe.diffs_txt_short ~= nil and not self.tooltip_alt;
        local rows = {};
        included_changes_row(rows);
        text_rows(rows, shortened and pframe.diffs_txt_short or pframe.diffs_txt);
        box_tooltip_body(self, L["Right click: Choose stat lines"], rows, shortened);
    end);
    scroll_on_wheel(diffs_area);
    diffs_area:SetScript("OnMouseDown", function(self, button)
        if button == "RightButton" then
            open_stat_lines();
            return;
        end
        dump_text(
            L["Effect changes"],
            with_included_changes(pframe.diffs_txt),
            300,
            400
        );
    end);
    pframe.diffs_area = diffs_area;
    pframe.diffs_fontstr = diffs_area.fontstr;
    local stat_lines_btn = CreateFrame("Button", nil, diffs_area);
    stat_lines_btn:SetSize(11, 11);
    stat_lines_btn:SetPoint("TOPRIGHT", -3, -3);
    diffs_area.fontstr:SetPoint("CENTER", -6, 0);
    stat_lines_btn:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton");
    stat_lines_btn:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton", "ADD");
    stat_lines_btn:GetHighlightTexture():SetAlpha(0.5);
    stat_lines_btn:SetScript("OnClick", open_stat_lines);
    stat_lines_btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(L["Choose stat lines"]);
        GameTooltip:AddLine(L["Tooltip"].." -> "..L["Stat lines"], 0.6, 0.6, 0.6);
        GameTooltip:Show();
    end);
    stat_lines_btn:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);

    pframe.flow_arrow_spells = flow_arrow();
    local sheet_area = result_box(L["Sheet"], end_box_width);
    local portrait = sheet_area:CreateTexture(nil, "ARTWORK");
    portrait:SetSize(20, 20);
    sheet_area.fontstr:SetPoint("CENTER", 11, 0);
    portrait:SetPoint("RIGHT", sheet_area.fontstr, "LEFT", -4, 0);
    SetPortraitTexture(portrait, "player");
    pframe:HookScript("OnShow", function()
        SetPortraitTexture(portrait, "player");
    end);
    sheet_area:SetScript("OnEnter", function(self)
        sheet_tooltip(self);
    end);
    scroll_on_wheel(sheet_area);
    sheet_area:SetScript("OnMouseDown", function(self, button)
        if button == "RightButton" then
            open_stat_lines();
            return;
        end
        sheet_dump();
    end);
    pframe.sheet_area = sheet_area;

    -- the plan changes stats, stats change spell results: Stats -> Spells, then the sheet after a gap
    local row_y = pframe.y_offset;
    local x = label_width;
    for _, v in ipairs({ { diffs_area, change_box_width }, { pframe.flow_arrow_spells }, { spells_area, change_box_width },
                         { sheet_area, end_box_width } }) do
        local region, width = v[1], v[2];
        region:ClearAllPoints();
        if width then
            if region == sheet_area then
                x = x + sheet_gap;
            end
            region:SetPoint("TOPLEFT", x, row_y);
            x = x + width;
        else
            region:SetPoint("TOPLEFT", x + box_spacing, row_y - (30 - flow_arrow_size) / 2);
            x = x + flow_arrow_space;
        end
    end

    -- the subtab row takes the 34 above the subframes
    pframe.y_offset = pframe.y_offset - 30 - 38;

    local tabs = {
        {"items", L["Item planner"]},
        {"stats", L["Custom stats"]},
        {"talents", L["Talents"]},
        {"buffs", L["Buffs"]},
    };

    create_subtabs(pframe, tabs);
    local subframe_height = pframe:GetHeight() + pframe.y_offset;

    pframe.items.working = working_item_plan;
    pframe.stats.working = working_stats;
    pframe.talents.working = working_talents;
    pframe.buffs.working = working_buffs;

    pframe.buffs.on_show = function()
        update_buffs_frame(pframe.buffs);
    end;
    pframe.talents.on_show = update_talents_frame;

    -- Item planner subframe
    create_calculator_items_subframe(pframe);


    -- Manual stats tabbed subframe
    create_calculator_stats_subframe(pframe);

    -- Talents tabbed subframe
    create_calculator_talents_subframe(pframe);

    -- Buffs tabbed subframe
    do
        local bf = pframe.buffs;
        bf.buffs_cfg = function()
            return working_buffs;
        end;
        bf.cfg_changed = refresh_plan_state;
        bf.list_enabled = function()
            return working_buffs.use_custom;
        end;
        bf.on_update = function()
            pframe.buffs_tab:set_changed(working_buffs.use_custom);
            bf.custom_buffs_btn:SetChecked(working_buffs.use_custom);
            bf.preserve_buffs_btn:SetChecked(working_buffs.preserve_active);
        end;
        bf.lname_to_id = forced_buffs_lname_to_id;
        bf.name_prefix = "__sc_frame_buffs_";

        bf.y_offset = bf.y_offset - 5;

        f = CreateFrame("CheckButton", "__sc_frame_calculator_custom_buffs", bf, "ChatConfigCheckButtonTemplate");
        f:SetPoint("TOPLEFT", bf, 0, bf.y_offset);
        getglobal(f:GetName() .. 'Text'):SetText(L["Apply selected"]);
        f:SetScript("OnClick", function(self)
            sc.loadouts.force_update = true;
            pframe.calculator_plan_changed = true;
            working_buffs.use_custom = self:GetChecked();
            update_buffs_frame(bf);
            refresh_plan_state();
        end);
        bf.custom_buffs_btn = f;

        f = CreateFrame("CheckButton", "__sc_frame_calculator_preserve_buffs", bf, "ChatConfigCheckButtonTemplate");
        f:SetPoint("TOPLEFT", bf, 173, bf.y_offset);
        getglobal(f:GetName() .. 'Text'):SetText(L["Preserve active"]);
        f:SetScript("OnClick", function(self)
            sc.loadouts.force_update = true;
            pframe.calculator_plan_changed = true;
            working_buffs.preserve_active = self:GetChecked();
            refresh_plan_state();
        end);
        bf.preserve_buffs_btn = f;

        bf.legend_y_offset = bf.y_offset - 8;
        bf.y_offset = bf.y_offset - 25;

        -- create_buffs_list puts the two lists 36 below its y offset
        bf.list_height = subframe_height + bf.y_offset - 36 - bottom_button_space;
        create_buffs_list(bf);
        bf.fadeable_checkboxes[#bf.fadeable_checkboxes + 1] = bf.preserve_buffs_btn;

        f = bottom_right_button(bf, L["Buff defaults"]);
        f:SetScript("OnClick", function()
            for k, v in pairs(default_buffs_plan) do
                working_buffs[k] = type(v) == "table" and {} or v;
            end
            pframe.calculator_plan_changed = true;
            update_buffs_frame(bf);
            refresh_plan_state();
        end);
    end

    update_calculator_item_planner();
    pframe.items_tab:Click();
end

ui.create_buffs_list                 = create_buffs_list;
ui.create_sw_ui_calculator_frame     = create_sw_ui_calculator_frame;
ui.effects_from_ui_stats_diff        = effects_from_ui_stats_diff;
ui.forced_buffs_lname_to_id          = forced_buffs_lname_to_id;
ui.update_buffs_frame                = update_buffs_frame;
ui.update_calculator_character_items = update_calculator_character_items;
ui.update_talents_frame              = update_talents_frame;
