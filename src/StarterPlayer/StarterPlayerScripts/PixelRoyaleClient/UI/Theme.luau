-- PixelRoyale UI theme (ARCHITECTURE section 10): colours, font, sizes and timings.
local Theme = {}

Theme.Colors = {
    PanelFill = Color3.fromRGB(43, 34, 87),
    InnerFill = Color3.fromRGB(58, 47, 120),
    BorderGold = Color3.fromRGB(232, 185, 47),
    BorderDark = Color3.fromRGB(18, 12, 36),
    Shadow = Color3.fromRGB(0, 0, 0),
    Purple = Color3.fromRGB(122, 76, 217),
    Blue = Color3.fromRGB(62, 142, 222),
    Green = Color3.fromRGB(63, 184, 74),
    Red = Color3.fromRGB(217, 72, 72),
    HealthGreen = Color3.fromRGB(75, 214, 90),
    ShieldBlue = Color3.fromRGB(71, 168, 255),
    White = Color3.fromRGB(255, 255, 255),
    Gold = Color3.fromRGB(255, 213, 74),
    Grey = Color3.fromRGB(96, 88, 128),
    Backdrop = Color3.fromRGB(20, 14, 42),
    BackdropLow = Color3.fromRGB(44, 24, 84),
    Dim = Color3.fromRGB(0, 0, 0),
    Orange = Color3.fromRGB(255, 140, 40), -- Phase 6: studio save badge
}

Theme.Alpha = {
    Shadow = 0.4, -- shadow is 60 % opaque
}

Theme.Sizes = {
    Shadow = 4,
    OuterBorder = 3,
    InnerBorder = 2,
    ButtonLift = 2,
    ButtonDepth = 4,
}

Theme.TweenTime = {
    Button = 0.08,
    Pop = 0.15,
    Fade = 0.2,
    Toast = 0.25,
    Tab = 0.15,
}

-- Phase 5 lobby layout constants (ARCHITECTURE sections 29-30).
Theme.Layout = {
    PhoneShortSide = 520, -- phone = PreferredInput Touch and viewport short side below this (px)
    TapMin = 44, -- minimum phone tap target (px, screen space)
    TabSlidePx = 12, -- tab content slide on switch
    TabFadeTime = 0.15, -- tab content fade on switch
    SelectionPx = 4, -- gamepad selection outline thickness
}

Theme.Font = Font.fromEnum(Enum.Font.Arcade)

return Theme
