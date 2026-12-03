local _, sc = ...;

local L                     = sc.L;
local talents               = sc.talents;
local talent_layout         = talents.talent_layout;
local talent_tree_points    = talents.talent_tree_points;
local talent_ranks_total    = talents.talent_ranks_total;
local talent_unlocked       = talents.talent_unlocked;
local talent_can_add        = talents.talent_can_add;
local talent_can_remove     = talents.talent_can_remove;

local ui = sc.ui;
local font = ui.font;

-------------------------------------------------------------------------
local button_size = 26;
local col_step = 36;
local max_row_step = 34;
local tree_width = 3 * col_step + button_size + 10;
local tree_gap = 12;
local header_height = 20;
local points_height = 20;

local function talent_name(talent)
    return talent.name or talent.spell and C_Spell.GetSpellName(talent.spell) or "?";
end

local spell_description = C_Spell and C_Spell.GetSpellDescription or GetSpellDescription;

local function write_talent_tooltip(picker, btn)
    local talent = btn.talent;
    local layout = picker.layout;
    local ranks = picker.ranks;
    local rank = ranks[talent.idx] or 0;
    GameTooltip:SetOwner(btn, "ANCHOR_RIGHT");
    if talent.entry_id and GameTooltip.AppendInfo then
        GameTooltip:SetText(talent_name(talent), 1, 1, 1);
        GameTooltip:AppendInfo("GetTraitEntry", talent.entry_id, math.max(rank, 1));
        if rank > 0 and rank < talent.max_rank then
            GameTooltip:AddLine(" ");
            GameTooltip:AddLine(TOOLTIP_TALENT_NEXT_RANK, 1, 1, 1);
            GameTooltip:AppendInfo("GetTraitEntry", talent.entry_id, rank + 1);
        end
    elseif talent.rank_spells then
        GameTooltip:SetSpellByID(talent.rank_spells[math.max(rank, 1)]);
        local next_spell = rank > 0 and talent.rank_spells[rank + 1];
        local next_desc = next_spell and spell_description and spell_description(next_spell);
        if next_desc and next_desc ~= "" then
            GameTooltip:AddLine(" ");
            GameTooltip:AddLine(TOOLTIP_TALENT_NEXT_RANK, 1, 1, 1);
            GameTooltip:AddLine(next_desc, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true);
        end
    elseif talent.spell then
        GameTooltip:SetSpellByID(talent.spell);
    else
        GameTooltip:SetText(talent_name(talent));
    end
    GameTooltip:AddLine(string.format(TOOLTIP_TALENT_RANK, rank, talent.max_rank), 1, 1, 1);
    local red = RED_FONT_COLOR;
    local above = talent_tree_points(layout, ranks, talent.tree, talent.row);
    if above < talent.gate then
        GameTooltip:AddLine(string.format(TOOLTIP_TALENT_TIER_POINTS, talent.gate, layout.trees[talent.tree].name or ""),
                            red.r, red.g, red.b);
    end
    for _, idx in ipairs(talent.requires_all) do
        local req = layout.by_idx[idx];
        if (ranks[idx] or 0) < req.max_rank then
            GameTooltip:AddLine(string.format(TOOLTIP_TALENT_PREREQ, req.max_rank, talent_name(req)), red.r, red.g, red.b);
        end
    end
    if #talent.requires_any > 0 and not talent_unlocked(layout, ranks, talent) and above >= talent.gate then
        local names = {};
        for _, idx in ipairs(talent.requires_any) do
            names[#names + 1] = talent_name(layout.by_idx[idx]);
        end
        local first = layout.by_idx[talent.requires_any[1]];
        GameTooltip:AddLine(string.format(TOOLTIP_TALENT_PREREQ, first.max_rank, table.concat(names, " / ")),
                            red.r, red.g, red.b);
    end
    if picker.editable then
        if talent_can_add(layout, ranks, talent.idx) then
            local green = GREEN_FONT_COLOR;
            GameTooltip:AddLine(TALENT_BUTTON_TOOLTIP_PURCHASE_INSTRUCTIONS, green.r, green.g, green.b);
        end
        if talent_can_remove(layout, ranks, talent.idx) then
            GameTooltip:AddLine(TALENT_BUTTON_TOOLTIP_REFUND_INSTRUCTIONS, red.r, red.g, red.b);
        end
    end
    GameTooltip:Show();
end

local function update_picker(picker)
    local layout = picker.layout;
    local ranks = picker.ranks;
    local total = talent_ranks_total(ranks);

    local over = total > picker.points;
    picker.points_fstr:SetText(string.format(L["Points %s / %d"],
                                             over and RED_FONT_COLOR:WrapTextInColorCode(total) or total,
                                             picker.points));
    picker.over_alert:SetShown(over);
    picker.clear_btn:SetShown(picker.editable);

    for tree, tree_frame in ipairs(picker.tree_frames) do
        tree_frame.header:SetText(string.format("%s (%d)", layout.trees[tree].name or "",
                                                talent_tree_points(layout, ranks, tree)));
    end
    for _, btn in ipairs(picker.buttons) do
        local talent = btn.talent;
        local rank = ranks[talent.idx] or 0;
        local unlocked = talent_unlocked(layout, ranks, talent);
        btn.rank_fstr:SetText(rank);
        btn.icon:SetDesaturated(not unlocked and rank == 0);
        local c;
        if rank > 0 and not unlocked then
            c = RED_FONT_COLOR;
        elseif rank >= talent.max_rank then
            c = NORMAL_FONT_COLOR;
        elseif unlocked and (rank > 0 or total < picker.points) then
            c = GREEN_FONT_COLOR;
        end
        if c then
            btn.border:SetColorTexture(c.r, c.g, c.b, 1);
            btn.rank_fstr:SetTextColor(c.r, c.g, c.b);
        else
            btn.border:SetColorTexture(0.3, 0.3, 0.3, 1);
            btn.rank_fstr:SetTextColor(0.6, 0.6, 0.6);
        end
        btn.rank_fstr:SetShown(rank > 0 or unlocked);
        btn.rank_bg:SetShown(rank > 0 or unlocked);
    end
    for _, line in ipairs(picker.lines) do
        local full = (ranks[line.from] or 0) >= layout.by_idx[line.from].max_rank;
        if full then
            line:SetColorTexture(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, 0.9);
        else
            line:SetColorTexture(0.4, 0.4, 0.4, 0.9);
        end
    end
    if picker.hovered and GameTooltip:IsOwned(picker.hovered) then
        write_talent_tooltip(picker, picker.hovered);
    end
end

local function button_center(talent, row_step)
    return (talent.col - 1) * col_step + button_size / 2 + 5,
        -header_height - (talent.row - 1) * row_step - button_size / 2;
end

-- A talent tree view over ranks[idx]. picker:set(ranks, editable, points) shows them; an editable picker changes its
-- own copy on clicks within the rules and calls on_change(ranks). Points past the cap are allowed, but shown as
-- over it. Rows get closer when the trees would not fit max_height. Nil when the client has no layout.
local function create_talent_picker(parent, x, y, max_height, on_change)
    local layout = talent_layout();
    if not layout then
        return nil;
    end
    local rows = 1;
    for _, talent in pairs(layout.by_idx) do
        rows = math.max(rows, talent.row);
    end
    local row_step = max_row_step;
    if max_height and max_height > 0 then
        row_step = math.max(button_size + 2,
                            math.min(max_row_step, math.floor((max_height - points_height - header_height) / rows)));
    end
    local picker = { layout = layout, ranks = {}, points = 0, editable = false, buttons = {}, lines = {},
                     tree_frames = {} };
    local frame = CreateFrame("Frame", nil, parent);
    frame:SetPoint("TOPLEFT", x, y);
    frame:SetSize(3 * tree_width + 2 * tree_gap, points_height + header_height + rows * row_step);
    picker.frame = frame;

    picker.points_fstr = frame:CreateFontString(nil, "OVERLAY");
    picker.points_fstr:SetFontObject(font);
    picker.points_fstr:SetPoint("TOPLEFT", 5, -4);
    picker.points_fstr:SetTextColor(1, 1, 1);

    local over_alert = CreateFrame("Frame", nil, frame);
    over_alert:SetSize(16, 16);
    over_alert:SetPoint("LEFT", picker.points_fstr, "RIGHT", 3, 0);
    local alert_tex = over_alert:CreateTexture(nil, "ARTWORK");
    alert_tex:SetAllPoints();
    alert_tex:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew");
    over_alert:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(L["More points than the level allows"], 1, 1, 1);
        GameTooltip:Show();
    end);
    over_alert:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);
    picker.over_alert = over_alert;

    local clear_btn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
    clear_btn:SetHeight(18);
    clear_btn:SetNormalFontObject(GameFontNormalSmall);
    clear_btn:SetHighlightFontObject(GameFontHighlightSmall);
    clear_btn:SetText(CLEAR_ALL);
    clear_btn:SetWidth(math.ceil(clear_btn:GetFontString():GetStringWidth()) + 24);
    clear_btn:SetPoint("TOPRIGHT", -5, 0);
    clear_btn:SetScript("OnClick", function()
        on_change({});
    end);
    picker.clear_btn = clear_btn;

    for tree, tree_layout in ipairs(layout.trees) do
        local tree_frame = CreateFrame("Frame", nil, frame);
        tree_frame:SetPoint("TOPLEFT", (tree - 1) * (tree_width + tree_gap), -points_height);
        tree_frame:SetSize(tree_width, header_height + rows * row_step);
        local bg = tree_frame:CreateTexture(nil, "BACKGROUND");
        bg:SetAllPoints();
        bg:SetColorTexture(0, 0, 0, 0.35);

        local icon = tree_frame:CreateTexture(nil, "ARTWORK");
        icon:SetSize(14, 14);
        icon:SetPoint("TOPLEFT", 4, -3);
        icon:SetTexture(tree_layout.icon);
        tree_frame.header = tree_frame:CreateFontString(nil, "OVERLAY");
        tree_frame.header:SetFontObject(GameFontNormalSmall);
        tree_frame.header:SetPoint("LEFT", icon, "RIGHT", 4, 0);
        picker.tree_frames[tree] = tree_frame;

        for _, talent in ipairs(tree_layout.talents) do
            local cx, cy = button_center(talent, row_step);
            for _, list in ipairs({ talent.requires_all, talent.requires_any }) do
                for _, from in ipairs(list) do
                    local fx, fy = button_center(layout.by_idx[from], row_step);
                    local line = tree_frame:CreateLine(nil, "ARTWORK");
                    line:SetThickness(2);
                    line:SetStartPoint("TOPLEFT", tree_frame, fx, fy);
                    line:SetEndPoint("TOPLEFT", tree_frame, cx, cy);
                    line.from = from;
                    table.insert(picker.lines, line);
                end
            end

            local btn = CreateFrame("Button", nil, tree_frame);
            btn:SetSize(button_size, button_size);
            btn:SetPoint("CENTER", tree_frame, "TOPLEFT", cx, cy);
            btn.talent = talent;
            btn.border = btn:CreateTexture(nil, "BACKGROUND");
            btn.border:SetPoint("TOPLEFT", -2, 2);
            btn.border:SetPoint("BOTTOMRIGHT", 2, -2);
            btn.icon = btn:CreateTexture(nil, "ARTWORK");
            btn.icon:SetAllPoints();
            btn.icon:SetTexture(talent.icon or talent.spell and C_Spell.GetSpellTexture(talent.spell) or 134400);
            btn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD");
            btn.rank_bg = btn:CreateTexture(nil, "OVERLAY");
            btn.rank_bg:SetColorTexture(0, 0, 0, 0.8);
            btn.rank_bg:SetSize(11, 11);
            btn.rank_bg:SetPoint("BOTTOMRIGHT", 3, -3);
            btn.rank_fstr = btn:CreateFontString(nil, "OVERLAY");
            btn.rank_fstr:SetFontObject(NumberFontNormalSmall);
            btn.rank_fstr:SetPoint("CENTER", btn.rank_bg, "CENTER", 0, 0);
            btn.rank_fstr:SetDrawLayer("OVERLAY", 1);

            btn:RegisterForClicks("LeftButtonUp", "RightButtonUp");
            btn:SetScript("OnClick", function(self, mouse_button)
                if not picker.editable then
                    return;
                end
                local idx = self.talent.idx;
                local ranks = picker.ranks;
                local new_rank;
                if mouse_button == "RightButton" then
                    if talent_can_remove(layout, ranks, idx) then
                        new_rank = ranks[idx] - 1;
                    end
                elseif talent_can_add(layout, ranks, idx) then
                    new_rank = (ranks[idx] or 0) + 1;
                end
                if new_rank then
                    local changed = {};
                    for k, v in pairs(ranks) do
                        changed[k] = v;
                    end
                    changed[idx] = new_rank > 0 and new_rank or nil;
                    on_change(changed);
                end
            end);
            btn:SetScript("OnEnter", function(self)
                picker.hovered = self;
                write_talent_tooltip(picker, self);
            end);
            btn:SetScript("OnLeave", function()
                picker.hovered = nil;
                GameTooltip:Hide();
            end);
            table.insert(picker.buttons, btn);
        end
    end

    -- spell descriptions arrive on demand, the hovered tooltip is written again when one does
    if C_Spell and C_Spell.RequestLoadSpellData then
        for _, talent in pairs(layout.by_idx) do
            for _, spell in ipairs(talent.rank_spells or { talent.spell }) do
                C_Spell.RequestLoadSpellData(spell);
            end
        end
        frame:RegisterEvent("SPELL_DATA_LOAD_RESULT");
        frame:SetScript("OnEvent", function()
            if picker.hovered and GameTooltip:IsOwned(picker.hovered) then
                write_talent_tooltip(picker, picker.hovered);
            end
        end);
    end

    function picker:set(ranks, editable, points)
        self.ranks = ranks;
        self.editable = editable;
        self.points = points;
        update_picker(self);
    end

    return picker;
end

ui.create_talent_picker = create_talent_picker;
