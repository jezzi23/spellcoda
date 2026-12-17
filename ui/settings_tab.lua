local _, sc = ...;

local L                  = sc.L;
local client_matches     = sc.utils.client_matches;
local client_flags       = sc.client_flags;
local format_locale_dump = sc.loc.format_locale_dump;
local assign_color_tag   = sc.utils.assign_color_tag;
local effect_color       = sc.utils.effect_color;
local config             = sc.config;

local ui = sc.ui;
local average_proc_sidebuffer   = ui.average_proc_sidebuffer;
local defaults_button           = ui.defaults_button;
local dump_text                 = ui.dump_text;
local libDD                     = ui.libDD;
local libstub_icon              = ui.libstub_icon;
local make_divider              = ui.make_divider;
local make_help_icon_tooltip    = ui.make_help_icon_tooltip;
local multi_row_checkbutton     = ui.multi_row_checkbutton;
local register_text_frame_color = ui.register_text_frame_color;

local function create_sw_ui_settings_frame(pframe)

    local f, f_txt;

    pframe.y_offset = pframe.y_offset - 5;
    f_txt = pframe:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(GameFontNormal);
    f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset);
    f_txt:SetText(L["General settings"]);
    f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);

    pframe.y_offset = pframe.y_offset - 15;

    local general_settings = {
        {
            id = "general_libstub_minimap_icon",
            txt = L["Minimap icon"],
            func = function(self)

                local checked = self:GetChecked();
                if checked then
                    libstub_icon:Show(sc.core.addon_name);
                else
                    libstub_icon:Hide(sc.core.addon_name);
                end
                config.settings.libstub_icon_conf.hide = not checked;
            end,
        },
        {
            id = "general_spellbook_button",
            txt = L["Spellbook tab button"],
            func = function(self)
                if __sc_frame_spellbook_tab then
                    if self:GetChecked() then
                        __sc_frame_spellbook_tab:Show();
                    else
                        __sc_frame_spellbook_tab:Hide();
                    end
                end
            end,
        },
        {
            id = "general_version_mismatch_notify",
            txt = L["Notify about addon and client version mismatch"],
        },
    };

    multi_row_checkbutton(general_settings, pframe, 1);


    pframe.y_offset = pframe.y_offset - 10;

    if sc.loc.locale_found then

        make_divider(pframe);
        pframe.y_offset = pframe.y_offset - 10;
        f_txt = pframe:CreateFontString(nil, "OVERLAY");
        f_txt:SetFontObject(GameFontNormal);
        f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset);
        f_txt:SetText(string.format("%s | %s", L["Localization"], sc.locale));
        f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);

        if #sc.loc.missing_strings > 0 then
            f = CreateFrame("Button", nil, pframe, "UIPanelButtonTemplate");
            f:SetScript("OnClick", function()

                dump_text(
                    "Missing strings need to go into SpellCoda/locale/"..sc.locale..".lua",
                    format_locale_dump(sc.loc.missing_strings)
                );
            end);

            f:SetPoint("TOPLEFT", 130, pframe.y_offset+5);
            f:SetHeight(20);
            f:SetWidth(170);
            f:SetText(L["Show missing"]..": "..#sc.loc.missing_strings);
        end

        if #sc.loc.obsolete_strings > 0 then
            f = CreateFrame("Button", nil, pframe, "UIPanelButtonTemplate");
            f:SetScript("OnClick", function()

                dump_text(
                    "Obsolete strings should be removed from SpellCoda/locale/"..sc.locale..".lua",
                    format_locale_dump(sc.loc.obsolete_strings)
                );
            end);

            f:SetPoint("TOPLEFT", 300, pframe.y_offset+5);
            f:SetHeight(20);
            f:SetWidth(170);
            f:SetText(L["Show obsolete"]..": "..#sc.loc.obsolete_strings);
        end

        pframe.y_offset = pframe.y_offset - 15;

        f = CreateFrame("CheckButton", "__spellcoda_localization_btn", pframe, "ChatConfigCheckButtonTemplate");
        f:SetPoint("TOPLEFT", pframe, 5, pframe.y_offset);
        getglobal(f:GetName()..'Text'):SetText(L["Localization (requires /reload)"]);

        -- bypass profile storage for this one, make account wide
        if __sc_p_acc.localization_use then
            f:SetChecked(true);
        else
            f:SetChecked(false);
        end
        f:SetScript("OnClick", function(self)
            __sc_p_acc.localization_use = self:GetChecked();
        end);

        pframe.y_offset = pframe.y_offset - 25;
    end

    if client_matches(client_flags.forever) then
        make_divider(pframe);
        pframe.y_offset = pframe.y_offset - 10;
        f_txt = pframe:CreateFontString(nil, "OVERLAY");
        f_txt:SetFontObject(GameFontNormal);
        f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset);
        f_txt:SetText(L["Secret buffs handling"]);
        f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);
        local help_icon = make_help_icon_tooltip(nil, pframe, L["Most buffs cannot be read while in combat"],
            L["These options are different ways to mitigate this limitation imposed on addons."].."\n"..
            L["Buffs tracked in Blizzard's Cooldown Manager are still followed."]);
        help_icon:SetPoint("LEFT", f_txt, "RIGHT", 2, 0);
        local shared_txt = pframe:CreateFontString(nil, "OVERLAY");
        shared_txt:SetFontObject(GameFontDisableSmall);
        shared_txt:SetPoint("LEFT", help_icon, "RIGHT", 6, 0);
        shared_txt:SetText(L["Shared by all profiles"]);

        pframe.y_offset = pframe.y_offset - 20;

        -- account wide, not profile settings: frame names without __sc_frame_setting_, which Defaults would reset
        f_txt = pframe:CreateFontString(nil, "OVERLAY");
        f_txt:SetFontObject(GameFontNormal);
        f_txt:SetPoint("TOPLEFT", pframe, 5, pframe.y_offset - 3);
        f_txt:SetText(L["Unseen buffs"]);
        f_txt:SetTextColor(1.0, 1.0, 1.0);

        local unseen = config.combat_unseen_buffs;
        local unseen_options = {
            { unseen.keep, L["Keep from combat start"] },
            { unseen.expire, L["Keep until expiration"] },
            { unseen.drop, L["Drop"] },
        };
        local dd = libDD:Create_UIDropDownMenu("__sc_frame_secret_buffs_unseen", pframe);
        dd:SetPoint("LEFT", f_txt, "RIGHT", -5, -3);
        libDD:UIDropDownMenu_SetWidth(dd, 170);
        -- saved data is loaded after the UI is built
        dd:HookScript("OnShow", function()
            for _, v in ipairs(unseen_options) do
                if __sc_p_acc.combat_unseen_buffs == v[1] then
                    libDD:UIDropDownMenu_SetText(dd, v[2]);
                end
            end
        end);
        libDD:UIDropDownMenu_SetInitializeFunction(dd, function()
            for _, v in ipairs(unseen_options) do
                libDD:UIDropDownMenu_AddButton({
                        text = v[2],
                        checked = __sc_p_acc.combat_unseen_buffs == v[1],
                        func = function()
                            sc.loadouts.force_update = true;
                            __sc_p_acc.combat_unseen_buffs = v[1];
                            libDD:UIDropDownMenu_SetText(dd, v[2]);
                        end
                    }
                );
            end
        end);

        pframe.y_offset = pframe.y_offset - 30;

        local bridge = LibStub("LibCombatAurasBridge-0.1", true);
        if bridge and bridge:IsAvailable() then
            local use_btn = CreateFrame("CheckButton", "__sc_frame_aura_bridge", pframe, "ChatConfigCheckButtonTemplate");
            use_btn:SetPoint("TOPLEFT", pframe, 0, pframe.y_offset);
            local use_txt = getglobal(use_btn:GetName()..'Text');
            use_txt:SetText(L["Use LibCombatAurasBridge"]);
            use_btn.tooltip = L["Tracks more buffs in combat. Experimental, needs a reload."];
            local reload_btn = ui.small_button(pframe, L["Reload"]);
            reload_btn:SetPoint("LEFT", use_txt, "RIGHT", 10, 0);
            reload_btn:SetScript("OnClick", ReloadUI);
            local status = pframe:CreateFontString(nil, "OVERLAY");
            status:SetFontObject(GameFontNormalSmall);
            status:SetTextColor(1.0, 0.5, 0.25);
            local status_hover = CreateFrame("Frame", nil, pframe);
            status_hover:SetAllPoints(status);
            status_hover:EnableMouse(true);
            status_hover:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                GameTooltip:SetText(bridge:GetStatusText(), 1, 1, 1, 1, true);
                GameTooltip:Show();
            end);
            status_hover:SetScript("OnLeave", function()
                GameTooltip:Hide();
            end);
            local options_btn = ui.small_button(pframe, L["Options"]);
            options_btn:SetPoint("LEFT", status, "RIGHT", 10, 0);
            options_btn:SetScript("OnClick", function()
                bridge:OpenOptions();
            end);
            use_btn.options_button = options_btn;
            local function refresh()
                local used = __sc_p_acc and __sc_p_acc.use_combat_auras_bridge;
                use_btn:SetChecked(used);
                reload_btn:SetShown(bridge:IsReloadNeeded());
                status:ClearAllPoints();
                status:SetPoint("LEFT", reload_btn:IsShown() and reload_btn or use_txt, "RIGHT", 10, 0);
                local state, reason = bridge:GetStatus();
                if not used then
                    status:SetText("");
                elseif state == "off" then
                    status:SetText(L["LibCombatAurasBridge is off"]);
                elseif state == "inactive" and reason then
                    status:SetText(string.format(L["Not active: %s"], reason));
                else
                    status:SetText("");
                end
                status_hover:SetShown(used and (state == "off" or state == "inactive" and reason ~= nil) or false);
            end
            use_btn:HookScript("OnShow", refresh);
            use_btn:SetScript("OnClick", function(self)
                local used = self:GetChecked() and true or false;
                __sc_p_acc.use_combat_auras_bridge = used;
                bridge:SetUsed("SpellCoda", used);
            end);
            bridge.RegisterCallback(use_btn, "StatusChanged", refresh);
            refresh();
            pframe.y_offset = pframe.y_offset - 25;
        end
    end

    make_divider(pframe);
    pframe.y_offset = pframe.y_offset - 10;
    f_txt = pframe:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(GameFontNormal);
    f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset);
    f_txt:SetText(L["Spell settings"]);
    f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);

    pframe.y_offset = pframe.y_offset - 15;

    local function choice_row(id, label, options, hint, on_change, tooltip)
        local txt = pframe:CreateFontString(nil, "OVERLAY");
        txt:SetFontObject(GameFontNormal);
        txt:SetPoint("TOPLEFT", 10, pframe.y_offset - 3);
        txt:SetText(label);
        txt:SetTextColor(1.0, 1.0, 1.0);
        local dd = libDD:Create_UIDropDownMenu("__sc_frame_setting_"..id, pframe);
        dd._type = "DropDownMenu";
        dd:SetPoint("TOPLEFT", 150, pframe.y_offset + 3);
        libDD:UIDropDownMenu_SetWidth(dd, 125);
        dd.init_func = function()
            for _, v in ipairs(options) do
                if config.settings[id] == v[1] then
                    libDD:UIDropDownMenu_SetText(dd, v[2]);
                end
            end
            if on_change then
                on_change();
            end
        end;
        libDD:UIDropDownMenu_SetInitializeFunction(dd, function()
            for _, v in ipairs(options) do
                libDD:UIDropDownMenu_AddButton({
                    text = v[2],
                    checked = config.settings[id] == v[1],
                    func = function()
                        config.settings[id] = v[1];
                        sc.loadouts.force_update = true;
                        dd.init_func();
                    end,
                    tooltipTitle = v[2],
                    tooltipText = v[3],
                    tooltipOnButton = v[3] ~= nil,
                });
            end
        end);
        if hint then
            local hint_txt = pframe:CreateFontString(nil, "OVERLAY");
            hint_txt:SetFontObject(ui.font);
            hint_txt:SetPoint("LEFT", dd, "RIGHT", -8, 3);
            hint_txt:SetText(hint);
            hint_txt:SetTextColor(0.6, 0.6, 0.6);
        end
        if tooltip then
            local function show(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
                GameTooltip:SetText(tooltip[1]);
                GameTooltip:AddLine(tooltip[2], 1, 1, 1, true);
                GameTooltip:Show();
            end
            local function hide()
                GameTooltip:Hide();
            end
            local hover = CreateFrame("Frame", nil, pframe);
            hover:SetAllPoints(txt);
            hover:EnableMouse(true);
            hover:SetScript("OnEnter", show);
            hover:SetScript("OnLeave", hide);
            dd.Button:HookScript("OnEnter", show);
            dd.Button:HookScript("OnLeave", hide);
        end
        pframe.y_offset = pframe.y_offset - 25;
    end

    choice_row("general_prio_heal", L["Hybrid spells prefer"], {
        { false, L["Damage"] },
        { true, L["Healing"] },
    }, L["CTRL switches it in tooltips"], nil, { L["Hybrid spells"], L["Spells with both damage and healing. Sets which one tooltips and the overlay show."] });
    choice_row("general_prio_multiplied_effect", L["Default effect"], {
        { true, L["Optimistic (AoE)"], L["Expected effect on all targets: up to the spell's target limit or bounces, unlimited AoE uses the target count set in Loadout"] },
        { false, L["Single effect"], L["Expected effect on one target"] },
    }, L["ALT switches it in tooltips"]);

    make_divider(pframe);
    pframe.y_offset = pframe.y_offset - 10;
    f_txt = pframe:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(GameFontNormal);
    f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset);
    f_txt:SetText(L["Procs"]);
    f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);
    pframe.y_offset = pframe.y_offset - 15;

    multi_row_checkbutton({
        {
            id = "general_on_hit_procs",
            txt = L["Proc damage and healing"],
            tooltip = L["Extra hits, heals and attacks your abilities trigger"],
        },
    }, pframe, 1);

    -- averaged and ignored proc buffs stay out of the buff lists
    local function move_proc_buffs()
        local hidden = config.settings.general_proc_buffs ~= config.proc_buffs.while_active;
        local moved = false;
        for _, v in ipairs(sc.lookups.averaged_procs or {}) do
            if hidden and sc.class_buffs[v] then
                average_proc_sidebuffer[v] = sc.class_buffs[v];
                sc.class_buffs[v] = nil;
                moved = true;
            elseif not hidden and average_proc_sidebuffer[v] then
                sc.class_buffs[v] = average_proc_sidebuffer[v];
                average_proc_sidebuffer[v] = nil;
                moved = true;
            end
        end
        if moved then
            sc.buffs.buff_tables_changed();
        end
    end
    local proc_buffs = config.proc_buffs;
    choice_row("general_proc_buffs", L["Proc buffs"], {
        { proc_buffs.averaged, L["Averaged"], L["Applied as their expected effect on every cast. Example: a chance to proc Clearcasting lowers every mana spell's expected cost."] },
        { proc_buffs.while_active, L["While active"], L["Applied only while you have the buff"] },
        { proc_buffs.ignored, L["Ignored"], L["Never applied"] },
    }, nil, move_proc_buffs);

    pframe.y_offset = pframe.y_offset - 10;
    make_divider(pframe);
    pframe.y_offset = pframe.y_offset - 10;

    f_txt = pframe:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(GameFontNormal);
    f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset);
    f_txt:SetText(L["Color palette RGB"]);
    f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);

    pframe.y_offset = pframe.y_offset - 20;

    local color_tags = {
        {"normal", L["Normal"]},
        {"crit", L["Critical"]},
        {"partial_hits", L["Partial hits"]},
        {"old_rank", L["Old rank"]},
        {"target_info", L["Target info"]},
        {"avoidance_info", L["Avoidance/mitigation info"]},
        {"expectation", L["Effect expectation"]},
        {"effect_per_sec", L["Effect per sec"]},
        {"threat", L["Threat"]},
        {"execution_time", L["Execution time"]},
        {"cost", L["Cost"]},
        {"effect_per_cost", L["Effect per cost"]},
        {"cost_per_sec", L["Cost per second"]},
        {"effect_until_oom", L["Effect until OOM"]},
        {"casts_until_oom", L["Casts until OOM"]},
        {"time_until_oom", L["Time until OOM"]},
        {"sp_effect", L["Spell info internals (coefs etc)"]},
        {"stat_weights", L["Stat weights"]},
        {"spell_rank", L["Spell rank"]},
    };
    local color_comps = {"_r", "_g", "_b"};
    local selected_color = 1;

    -- settings is the profile the edit started on, a profile switch while the picker is open leaves the new one alone
    local function set_color(settings, tag, r, g, b)
        for i, c in ipairs({r, g, b}) do
            local val = math.floor(c * 255 + 0.5);
            settings["general_color_"..tag..color_comps[i]] = val;
            if settings == config.settings then
                assign_color_tag(tag, i, val);
            end
        end
        if settings == config.settings then
            sc.ui.apply_colors(tag);
        end
    end

    local function set_default_color(tag)
        local d = config.default_settings;
        local key = "general_color_"..tag;
        set_color(config.settings, tag, d[key.."_r"]/255, d[key.."_g"]/255, d[key.."_b"]/255);
    end

    local color_dd = libDD:Create_UIDropDownMenu("__sc_frame_color_tag", pframe);
    color_dd:SetPoint("TOPLEFT", -6, pframe.y_offset+3);

    local swatch = CreateFrame("Button", nil, pframe);
    swatch:SetSize(20, 20);
    swatch:SetPoint("TOPLEFT", 225, pframe.y_offset);
    local swatch_border = swatch:CreateTexture(nil, "BACKGROUND");
    swatch_border:SetAllPoints();
    swatch_border:SetColorTexture(0.8, 0.8, 0.8, 1.0);
    swatch.tex = swatch:CreateTexture(nil, "ARTWORK");
    swatch.tex:SetPoint("TOPLEFT", 2, -2);
    swatch.tex:SetPoint("BOTTOMRIGHT", -2, 2);
    local swatch_hl = swatch:CreateTexture(nil, "HIGHLIGHT");
    swatch_hl:SetAllPoints(swatch.tex);
    swatch_hl:SetColorTexture(1.0, 1.0, 1.0, 0.25);

    local function show_selected_color()
        local tag = color_tags[selected_color][1];
        libDD:UIDropDownMenu_SetText(color_dd, color_tags[selected_color][2]);
        color_dd.Text:SetTextColor(effect_color(tag));
        register_text_frame_color(color_dd.Text, tag);
        swatch.tex:SetColorTexture(effect_color(tag));
        register_text_frame_color(swatch.tex, tag);
    end

    libDD:UIDropDownMenu_SetWidth(color_dd, 190);
    libDD:UIDropDownMenu_SetInitializeFunction(color_dd, function()
        for i, v in ipairs(color_tags) do
            local r, g, b = effect_color(v[1]);
            libDD:UIDropDownMenu_AddButton({
                text = CreateColor(r, g, b, 1.0):WrapTextInColorCode(v[2]),
                checked = i == selected_color,
                func = function()
                    selected_color = i;
                    show_selected_color();
                end,
            });
        end
    end);

    swatch:SetScript("OnClick", function()
        local tag = color_tags[selected_color][1];
        local settings = config.settings;
        local r, g, b = effect_color(tag);
        ColorPickerFrame:SetupColorPickerAndShow({
            r = r,
            g = g,
            b = b,
            hasOpacity = false,
            swatchFunc = function()
                set_color(settings, tag, ColorPickerFrame:GetColorRGB());
            end,
            cancelFunc = function()
                set_color(settings, tag, ColorPickerFrame:GetPreviousValues());
            end,
        });
    end);

    f = CreateFrame("Button", nil, pframe, "UIPanelButtonTemplate");
    f:SetPoint("TOPLEFT", 255, pframe.y_offset+1);
    f:SetText(L["Default"]);
    f:SetWidth(80);
    f:SetScript("OnClick", function()
        set_default_color(color_tags[selected_color][1]);
    end);

    pframe.y_offset = pframe.y_offset - 25;

    show_selected_color();

    pframe.y_offset = pframe.y_offset - 10;
    make_divider(pframe);
    pframe.y_offset = pframe.y_offset - 10;
    f_txt = pframe:CreateFontString(nil, "OVERLAY");
    f_txt:SetFontObject(GameFontNormal);
    f_txt:SetPoint("TOPLEFT", 0, pframe.y_offset);
    f_txt:SetText(L["Debug"]);
    f_txt:SetTextColor(232.0/255, 225.0/255, 32.0/255);

    pframe.y_offset = pframe.y_offset - 15;

    local debug_settings = {
        {
            id = "general_calc_global_compare",
            txt = L["Enable calculator mode globally, even if tab is closed"],
        },
        {
            id = "general_calc_stats_raw_dump",
            txt = L["Debug: Effect diffs visualizations as raw dump"],
        },
    };
    multi_row_checkbutton(debug_settings, pframe, 1);

    defaults_button(pframe, L["General defaults"], L["Settings"], function()
        for _, v in ipairs(color_tags) do
            set_default_color(v[1]);
        end
        show_selected_color();
    end);
end

ui.create_sw_ui_settings_frame = create_sw_ui_settings_frame;
