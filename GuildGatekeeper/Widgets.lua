-- Guild Gatekeeper: widgets Blizzard doesn't ship.
--
-- GuildGatekeeperHorizontalScrollBar (template in Widgets.xml) is Blizzard's
-- vertical "Minimal" scroll bar (the one in Guild & Communities) turned
-- sideways. Blizzard only provides Minimal art for vertical bars, so every
-- piece reuses that art rotated 90 degrees counter-clockwise: top becomes
-- left, the up arrow points left, the down arrow points right. Button-state
-- logic (hover, pressed, disabled) is Blizzard's own Minimal mixins; only how
-- the textures are drawn is overridden here.
local _, ns = ...

-- Draws an atlas rotated 90 degrees counter-clockwise and swaps its size.
-- SetTexCoord's 8-value form maps the displayed corners UL, LL, UR, LR to
-- source corners UR, UL, LR, LL.
local function SetRotatedAtlas(texture, atlas)
    local info = atlas and C_Texture.GetAtlasInfo(atlas)
    if not info then return end
    texture:SetTexture(info.file or info.filename)
    local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
    texture:SetTexCoord(r, t, l, t, r, b, l, b)
    texture:SetSize(info.height, info.width)
end
ns.SetRotatedAtlas = SetRotatedAtlas

GuildGatekeeperHScrollStepperMixin = CreateFromMixins(MinimalScrollBarStepperScriptsMixin)

function GuildGatekeeperHScrollStepperMixin:OnButtonStateChanged()
    SetRotatedAtlas(self.Texture, self:GetAtlas())
end

GuildGatekeeperHScrollThumbMixin = CreateFromMixins(MinimalScrollBarThumbScriptsMixin)

function GuildGatekeeperHScrollThumbMixin:OnButtonStateChanged()
    local middleAtlas, beginAtlas, endAtlas = self:GetAtlas()
    SetRotatedAtlas(self.Begin, beginAtlas)
    SetRotatedAtlas(self.End, endAtlas)
    SetRotatedAtlas(self.Middle, middleAtlas)
end

-- The middle piece is anchored between the end caps, so it simply stretches.
function GuildGatekeeperHScrollThumbMixin:OnSizeChanged()
end

function GuildGatekeeperHScrollTrack_OnLoad(track)
    SetRotatedAtlas(track.Begin, "minimal-scrollbar-track-top")
    SetRotatedAtlas(track.End, "minimal-scrollbar-track-bottom")
    SetRotatedAtlas(track.Middle, "!minimal-scrollbar-track-middle")
end
