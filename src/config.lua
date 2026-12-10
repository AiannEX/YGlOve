-- Constants for the LÖVE frontend: layout, sizes, fonts, colours and timings.
-- (Constants for the OCG core itself, including the request/response protocol numbers, live in src/engine/constants.lua.)
--
--   local Config = require("src.config")
--   Config.BOARD.CARD_W            -- sizes and positions are in the virtual 1920x1080 canvas (see src/ui/gfx.lua)
--   gfx.color(Config.COLOR.TITLE)  -- colours are { red, green, b [, a] } with components 0..1
--
-- Change a number here and every screen that uses it follows. Fonts: drop a .ttf at Config.FONT.PATH to replace
-- LÖVE's built-in font everywhere.

---Look and layout numbers (SCREEN, FONT, COLOR, BOARD, DUEL ...).
---@class Config
local Config = {}

-- Makes a colour table from 0-255 values. red, green, blue: red/green/blue 0..255; alpha: optional alpha 0..1. Returns { red, green, blue, a } in 0..1.
local function rgb(red, green, blue, alpha) return { red / 255, green / 255, blue / 255, alpha } end

----------------------------------------------------------------------------------------------
-- Screen and fonts
----------------------------------------------------------------------------------------------

Config.SCREEN = { W = 1920, H = 1080 }

Config.FONT = {
    PATH = "assets/fonts/ui.ttf", -- optional; the built-in font is used when this file does not exist
    XS = 14, SM = 16, MD = 18, LG = 20, XL = 22, XXL = 24,
    H3 = 28, H2 = 30, H1 = 42, LP = 44, HERO = 52, HUGE = 66, TITLE = 84,
}

Config.PATH = {
    PICS = "assets/pics",
    PIC_DIRS = { -- folders under PICS by picture kind (see src/ui/gfx.lua)
        official = "official",     -- artwork only, drawn into the card template
        overframe = "overframe",   -- whole-card art clipped by the template's overframe mask
        prerelease = "prerelease", -- finished card pictures, drawn as they are
    },
    SLEEVES = { "assets/sleeve", "assets/pics/sleeve" },
    IGNORED_PIC_DIRS = { field = true, sleeve = true }, -- folders under PICS that hold something other than card art
    COVER_NAME = "cover",                               -- picture used as a card back when there is no sleeve
}

----------------------------------------------------------------------------------------------
-- Colours
----------------------------------------------------------------------------------------------

Config.COLOR = {
    BACKGROUND = { 0.04, 0.05, 0.08 },
    BLACK = { 0, 0, 0 },

    -- text
    TITLE = { 1, 0.9, 0.5 },
    HEADING = { 1, 0.9, 0.6 },
    SUBTITLE = { 0.7, 0.75, 0.9 },
    TEXT = { 1, 1, 1 },
    TEXT_SOFT = { 0.9, 0.9, 0.95 },
    TEXT_LIGHT = { 0.85, 0.9, 1 },
    TEXT_BLURB = { 0.8, 0.85, 0.95 },
    TEXT_DIM = { 0.75, 0.8, 0.95 },
    TEXT_MUTED = { 0.6, 0.65, 0.8 },
    TEXT_FAINT = { 0.5, 0.55, 0.65 },
    ERROR = { 1, 0.6, 0.5 },
    WARNING = { 1, 0.55, 0.4 },
    NOTICE = { 1, 0.5, 0.45 },

    -- panels, rows and inputs
    PANEL_FILL = { 0.07, 0.08, 0.11 },
    PANEL_BORDER = { 0.35, 0.38, 0.48 },
    ROW = { 0.12, 0.19, 0.28 },
    ROW_HOVER = { 0.17, 0.19, 0.28 },
    ROW_SELECTED = { 0.22, 0.38, 0.62 },
    LIST_ROW = { 0.18, 0.22, 0.34 },
    LIST_ROW_HOVER = { 0.28, 0.36, 0.6 },
    INPUT_FILL = { 0.10, 0.11, 0.16 },
    INPUT_BORDER = { 0.5, 0.55, 0.7 },
    INPUT_BORDER_FOCUS = { 0.5, 0.65, 1 },
    INPUT_BORDER_IDLE = { 0.3, 0.35, 0.5 },

    BUTTON = {
        FILL = { 0.20, 0.27, 0.46 },
        HOVER = { 0.30, 0.42, 0.70 },
        DISABLED = { 0.18, 0.19, 0.22 },
        BORDER = { 0.7, 0.8, 1 },
        BORDER_DISABLED = { 0.3, 0.3, 0.35 },
        TEXT = { 1, 1, 1 },
        TEXT_DISABLED = { 0.5, 0.5, 0.5 },
    },

    -- outlines drawn around cards, zones and piles
    HIGHLIGHT = {
        SELECTABLE = { 1, 0.85, 0.2 },
        SELECTED = { 0.2, 1, 0.4 },
        TARGET = { 1, 0.3, 0.3 },
    },

    -- duel screen
    DUEL_FIELD = { 0.09, 0.11, 0.16 },
    ZONE_FILL = { 0.16, 0.19, 0.27, 0.9 },
    ZONE_BORDER = { 0.30, 0.35, 0.48 },
    ZONE_LABEL = { 0.45, 0.5, 0.62 },
    LP_VALUE = { 1, 0.95, 0.6 },
    CHAIN_HEADING = { 1, 0.7, 0.4 },
    INFO_NAME = { 1, 0.95, 0.7 },
    INFO_DESC = { 0.92, 0.92, 0.96 },
    LOG_TEXT = { 0.86, 0.88, 0.94, 0.95 },
    PROMPT_TITLE = { 1, 0.92, 0.6 },
    RESULT_TITLE = { 1, 0.9, 0.4 },
    DISCONNECT = { 1, 0.7, 0.6 },
    CURTAIN_FILL = { 0.03, 0.03, 0.06 },

    -- frames of cards that have no picture, by card type
    CARD_TYPE = {
        SPELL = { 0.10, 0.55, 0.50 }, TRAP = { 0.62, 0.20, 0.52 }, LINK = { 0.10, 0.30, 0.55 },
        XYZ = { 0.15, 0.15, 0.18 }, SYNCHRO = { 0.85, 0.85, 0.85 }, FUSION = { 0.50, 0.28, 0.62 },
        RITUAL = { 0.25, 0.40, 0.75 }, EFFECT = { 0.75, 0.42, 0.15 }, NORMAL = { 0.80, 0.70, 0.30 },
    },

    -- deck editor (sampled from deckedit.png)
    DECKEDIT = {
        BACKGROUND = rgb(44, 38, 101),
        PANEL = rgb(22, 19, 50),
        ACCENT = rgb(152, 143, 235),
        REMOVE = rgb(122, 40, 73),
        REMOVE_TEXT = rgb(150, 147, 178),
        ADD = rgb(30, 149, 72),
        TEXT = { 1, 1, 1 },
        PLACEHOLDER = rgb(79, 75, 122),
        COUNT_TEXT = rgb(172, 170, 189),
        MUTED_TEXT = rgb(172, 170, 189),
        STATUS_TEXT = { 0.85, 0.9, 1 },
        OVER_LIMIT = { 1, 0.5, 0.45 },
        TITLE_TEXT = rgb(202, 201, 217),
        TITLE_OUTLINE = { 0, 0, 0 },
        SELECTED_FRAME = rgb(150, 147, 50),
        SCROLLBAR = rgb(209, 208, 214),
        DROP_VALID = { 0.35, 0.9, 0.5 },    -- outline of the panel a dragged card can be dropped on
        DROP_INVALID = { 1, 0.4, 0.4 },     -- ... and of one that would refuse it
        DROP_REMOVE = { 1, 0.55, 0.45 },    -- the database panel while a deck card is over it (drop = remove)
        DROP_MARKER = { 1, 1, 1 },          -- the bar showing where a dragged card will be inserted
    },
}

----------------------------------------------------------------------------------------------
-- Widgets shared by all screens (src/ui/gfx.lua)
----------------------------------------------------------------------------------------------

Config.UI = {
    PANEL = { ALPHA = 0.92, RADIUS = 6 },
    BUTTON = { RADIUS = 5, TEXT_PAD = 4, BORDER = 1 },
    OUTLINE = { WIDTH = 4, WIDTH_SELECTED = 6, WIDTH_MEDIUM = 3, WIDTH_THIN = 2, MARGIN = 3, RADIUS = 6 },
    BADGE = { FONT = Config.FONT.SM, PAD_X = 6, HEIGHT = 23, RADIUS = 4, ALPHA = 0.85, TEXT_Y = 2 },
    CARET_ON = 0.5, -- the text caret is shown for this part of every second
    FLEX_LOG_LEVEL = 2,   -- FlexLove log verbosity (2 = warnings and errors only)
    DIALOG_Z = 100,       -- z of the first modal dialog; later ones stack above it
    POPUP_Z = 90,         -- z of popup menus (below dialogs)
    FIELD = { RADIUS = 5, BORDER = 2, PAD = 8, FONT = Config.FONT.MD, MAX_LENGTH = 64 },
    CHECKBOX = { BOX = 26, GAP = 10, BORDER = 2, RADIUS = 4, FONT = Config.FONT.MD },
    LIST_ROW = { RADIUS = 4, PAD = 12, FONT = Config.FONT.MD },
}

-- Colour sets of the Button widget by style (Config.COLOR.BUTTONS[style]) and of the TextField widget.
do
    local buttonColors = Config.COLOR.BUTTON
    Config.COLOR.BUTTONS = {
        DEFAULT = {
            FILL = buttonColors.FILL, HOVER = buttonColors.HOVER, PRESSED = { 0.14, 0.20, 0.38 }, DISABLED = buttonColors.DISABLED,
            BORDER = buttonColors.BORDER, BORDER_DISABLED = buttonColors.BORDER_DISABLED, TEXT = buttonColors.TEXT, TEXT_DISABLED = buttonColors.TEXT_DISABLED,
        },
        -- a button that is "on" (e.g. the chosen item of a list)
        SELECTED = {
            FILL = Config.COLOR.ROW_SELECTED, HOVER = { 0.3, 0.46, 0.72 }, PRESSED = { 0.16, 0.3, 0.52 },
            DISABLED = buttonColors.DISABLED, BORDER = buttonColors.BORDER, BORDER_DISABLED = buttonColors.BORDER_DISABLED,
            TEXT = buttonColors.TEXT, TEXT_DISABLED = buttonColors.TEXT_DISABLED,
        },
        -- the wide rows of a list
        ROW = {
            FILL = Config.COLOR.LIST_ROW, HOVER = Config.COLOR.LIST_ROW_HOVER, PRESSED = { 0.16, 0.2, 0.32 },
            DISABLED = buttonColors.DISABLED, BORDER = Config.COLOR.INPUT_BORDER_IDLE, BORDER_DISABLED = buttonColors.BORDER_DISABLED,
            TEXT = buttonColors.TEXT, TEXT_DISABLED = buttonColors.TEXT_DISABLED,
        },
    }
    -- deck editor buttons: a flat fill that brightens on hover, like the mockup
    local deckEditColors = Config.COLOR.DECKEDIT
    -- Builds the colour set of an editor button. fill: palette colour; text: label colour (default white).
    local function editorButton(fill, text)
        -- Lightens a colour. color: palette colour; amount: 0..1 (how far towards white).
        local function mix(color, amount) return { color[1] + (1 - color[1]) * amount, color[2] + (1 - color[2]) * amount, color[3] + (1 - color[3]) * amount } end
        return {
            FILL = fill, HOVER = mix(fill, 0.12), PRESSED = fill, DISABLED = { fill[1] * 0.5 + deckEditColors.BACKGROUND[1] * 0.5,
            fill[2] * 0.5 + deckEditColors.BACKGROUND[2] * 0.5, fill[3] * 0.5 + deckEditColors.BACKGROUND[3] * 0.5 }, BORDER = fill,
            BORDER_DISABLED = fill, TEXT = text or deckEditColors.TEXT, TEXT_DISABLED = deckEditColors.MUTED_TEXT,
        }
    end
    Config.COLOR.BUTTONS.EDIT_REMOVE = editorButton(deckEditColors.REMOVE, deckEditColors.REMOVE_TEXT)
    Config.COLOR.BUTTONS.EDIT_ADD = editorButton(deckEditColors.ADD)
    Config.COLOR.BUTTONS.EDIT_ACCENT = editorButton(deckEditColors.ACCENT)
    Config.COLOR.BUTTONS.EDIT_PANEL = editorButton(deckEditColors.PANEL)
    Config.COLOR.FIELDS = {
        DEFAULT = {
            FILL = Config.COLOR.INPUT_FILL, BORDER = Config.COLOR.INPUT_BORDER_IDLE, BORDER_FOCUS = Config.COLOR.INPUT_BORDER_FOCUS,
            TEXT = Config.COLOR.TEXT,
        },
        DECKEDIT = { FILL = deckEditColors.BACKGROUND, BORDER = deckEditColors.ACCENT, BORDER_FOCUS = deckEditColors.TEXT, TEXT = deckEditColors.TEXT },
    }
end

-- How a card is drawn (src/ui/gfx.lua)
Config.CARD = {
    FILTER = "linear",
    CORNER = 3,
    SHADOW_ALPHA = 0.35, SHADOW_RADIUS = 4,
    DIM_AMOUNT = 0.45,
    FLIP_HALF = 0.5, -- the card is edge-on at half a flip and shows its other side after it
    BACK = { -- card back used when there is no sleeve picture
        FILL = { 0.35, 0.20, 0.10 }, BORDER = { 0.60, 0.40, 0.18 }, INSET = 3,
        OVAL_FILL = { 0.20, 0.10, 0.35 }, OVAL_LINE = { 0.75, 0.55, 0.25 }, OVAL_W = 0.28, OVAL_H = 0.22,
    },
    FRAME = { -- text frame used when there is no card picture
        INSET = 3, HEADER_ALPHA = 0.35, HEADER_HEIGHT = 0.34, HEADER_RADIUS = 2,
        MIN_FONT = 10, MAX_FONT = 24, FONT_DIVISOR = 6.5, NAME_PAD_X = 4, NAME_PAD_Y = 5, BORDER_ALPHA = 0.9,
    },
    FACE = { -- card faces built from the Photoshop template (src/ui/cardface.lua)
        TEMPLATE = "assets/CardTemplate.psd",
        FONT_DIRS = { "assets/fonts" },        -- fonts for the template's text layers
        NAME_WIDTH = 408,                      -- template pixels the card name may use before it is squeezed
        TYPE_WIDTH = 460,                      -- same for the "[ Type / Ability ]" line
        PENDULUM_TEXT_LIMITS = { 190, 300 },   -- Pendulum Effect lengths that still fit the small / medium box
        MIPMAPS = true,                        -- smoother when cards are drawn much smaller than the template
        CACHE = 300,                           -- composed faces kept in memory (least recently drawn go first)
        FRAME_BUDGET = 0.012,                  -- seconds per frame spent composing faces (at least one face per frame)
    },
}
----------------------------------------------------------------------------------------------
-- Game Settings Menu
----------------------------------------------------------------------------------------------
Config.SETTINGS = {
    
}
----------------------------------------------------------------------------------------------
-- Animation (src/ui/sprite.lua; tweening is done by lib/flux.lua, so easing names are flux's:
-- linear, quadin, quadout, quadinout, cubicin ... backin, elasticout ...)
----------------------------------------------------------------------------------------------

Config.ANIM = {
    DEFAULT_TIME = 0.3,
    DEFAULT_EASE = "cubicout",
    FLIP_EASE = "quadinout",
}

----------------------------------------------------------------------------------------------
-- Duel board (src/ui/board.lua)
----------------------------------------------------------------------------------------------

Config.BOARD = {
    -- field cards, in virtual pixels
    CARD_W = 96, CARD_H = 138,
    PITCH = 117,  -- distance between columns
    LEFT = 225,   -- x of column 0
    COLUMNS = 8,
    HAND_W = 96, HAND_H = 138, OPP_HAND_W = 66, OPP_HAND_H = 96,
    HAND_GAP = 12, OPP_HAND_GAP = 9, HAND_SPAN = 960, HAND_LIFT = 12,
    ROW = { oppHand = 6, oppST = 111, oppM = 258, emz = 405, myM = 552, mySTrow = 699, myHand = 852 },
    COL = { EXTRA = 0, FIRST_ZONE = 1, GRAVE = 6, BANISHED = 7, DECK = 6, FIELD = 0 },
    EMZ_FIRST_COL = 2, EMZ_COL_STEP = 2,

    -- rotation: defense position is a quarter turn, the opponent's cards are turned around
    DEFENSE_ROTATION = -math.pi / 2,
    OPPONENT_ROTATION = math.pi,
    FLAT_EPSILON = 0.05,      -- how close to 0 / 180 degrees a card must be for its ATK/DEF to be drawn
    QUARTER_TURN_SIN = 0.5,   -- |sin(rotation)| above this means width and height are swapped

    -- timings (seconds) and animation tuning
    MOVE_TIME = 0.3, FLIP_TIME = 0.25, NUDGE_TIME = 0.12, PILE_FADE_TIME = 0.08,
    FAR_DISTANCE = 30,        -- a move longer than this uses MOVE_TIME, a shorter one NUDGE_TIME
    SPAWN_SCALE = 0.7, RETIRE_SCALE = 0.8,
    LIFT_SELECTABLE = 8, LIFT_DEFAULT = 3, -- shadow height
    SETTLED_ALPHA = 0.95,     -- overlays are only drawn on cards at least this opaque
    OTHER_LOCATION_PENALTY = 1000, -- when matching old sprites to cards, moving to another location costs this

    STATS = { FONT = Config.FONT.XS, PAD_X = 9, HEIGHT = 20, OFFSET_Y = 21, RADIUS = 4, ALPHA = 0.75, TEXT_X = 4, TEXT_Y = 2 },
    BADGE = { X = 3, Y = 3, STEP = 39, OVERLAY = { 0.1, 0.1, 0.3 }, COUNTER = { 0.4, 0.1, 0.1 } },
    SET_LABEL = { FONT = Config.FONT.XS, ALPHA = 0.9, X = 5, OFFSET_Y = 20 },
    ZONE_FRAME = { RADIUS = 6, LABEL_FONT = Config.FONT.XS, LABEL_OFFSET = 9, SELECTABLE_TINT = 0.18, SELECTED_TINT = 0.25 },
    PILE_BADGE = 3,
}

----------------------------------------------------------------------------------------------
-- Duel screen (src/scenes/duel.lua)
----------------------------------------------------------------------------------------------

Config.DUEL = {
    PANEL_X = 1410, -- left edge of the info / log column
    FIELD_BG = { X = 210, Y = 0, W = 960, H = 990, RADIUS = 15 },
    LP = { X = 21, TOP_Y = 138, BOTTOM_Y = 717, NAME_FONT = Config.FONT.LG, VALUE_FONT = Config.FONT.LP, VALUE_DY = 27 },
    TURN = { X = 15, W = 195, Y = 393, LINE = 27, FONT = Config.FONT.LG },
    CHAIN = { X = 1173, Y = 405, W = 225, LINE = 24, FONT = Config.FONT.MD },
    CHAIN_BUTTON = { X = 15, Y = 501, W = 180, H = 45, FONT = Config.FONT.LG },
    INFO = {
        Y = 12, W = 498, H = 642, ALPHA = 0.95, PAD = 15,
        PLACEHOLDER_FONT = Config.FONT.LG, PLACEHOLDER_Y = 300,
        CARD_DX = 135, CARD_CY = 195, CARD_W = 225, CARD_H = 322,
        TEXT_DX = 267, TEXT_W = 222, NAME_Y = 33, NAME_FONT = Config.FONT.XXL,
        BODY_FONT = Config.FONT.MD, STATS_Y = 93,
        DESC_DX = 18, DESC_Y = 378, DESC_W = 462,
    },
    LOG = { Y = 666, H = 318, ALPHA = 0.95, FONT = Config.FONT.MD, PAD_BOTTOM = 12, PAD_X = 15, TEXT_W = 468, MIN_Y = 675 },
    BAR = {
        Y = 996, H = 84, GAP_TO_PANEL = 9, MARGIN = 21,
        TITLE_FONT = Config.FONT.XL, TITLE_Y = 1020, TITLE_W = 720,
        NOTICE_FONT = Config.FONT.MD, NOTICE_Y = 999,
        BUTTON_W = 189, BUTTON_H = 51, BUTTON_Y = 1014, BUTTON_GAP = 12, BUTTON_FONT = Config.FONT.LG,
    },
    RESULT = {
        OVERLAY_ALPHA = 0.7, FONT = Config.FONT.HUGE, TITLE_Y = 420,
        DETAIL_FONT = Config.FONT.H3, DETAIL_Y = 510,
        BUTTON_W = 300, BUTTON_H = 66, BUTTON_Y = 555, BUTTON_FONT = Config.FONT.H3,
    },
    CURTAIN = { TITLE_FONT = Config.FONT.HERO, TITLE_Y = 390, HINT_FONT = Config.FONT.H3, HINT_Y = 480 },
}

----------------------------------------------------------------------------------------------
-- Prompts (src/ui/prompt.lua)
----------------------------------------------------------------------------------------------

Config.PROMPT = {
    MENU = { W = 330, ROW_H = 45, ROW_GAP = 6, PAD = 9, SCREEN_MARGIN = 15, ALPHA = 0.96, FONT = Config.FONT.LG },
}

----------------------------------------------------------------------------------------------
-- Modal dialogs (src/ui/modals.lua)
----------------------------------------------------------------------------------------------

Config.MODAL = {
    DIM_ALPHA = 0.62, -- how much the screen behind a modal is darkened
    ALPHA = 0.97,     -- panel opacity
    CHOICE = {
        WIDTH = 660, PAD = 30, PAD_TOP = 27, PAD_BOTTOM = 27, EXTRA_HEIGHT = 42, GAP = 21,
        TITLE_FONT = Config.FONT.H2, TEXT_FONT = Config.FONT.LG, BUTTON_FONT = Config.FONT.XL,
        BUTTON_INSET = 45, BUTTON_H = 54, BUTTON_PITCH = 66,
    },
    CARD_LIST = {
        ITEM_W = 132, ITEM_H = 189, GAP = 18, CAPTION_H = 69,
        SCREEN_MARGIN = 120, MAX_W = 1350, SIDE_PAD = 60, RESERVED_H = 225, HEADER_H = 105, FOOTER_H = 105,
        PAD = 30, TITLE_FONT = Config.FONT.H2, TITLE_Y = 18, SUBTITLE_FONT = Config.FONT.LG, SUBTITLE_Y = 60, GRID_Y = 99,
        CLIP_LEFT = 6, CLIP_TOP = 9, CLIP_RIGHT = 54,
        BADGE_OFFSET = 3, CAPTION_FONT = Config.FONT.SM, CAPTION_BLEED = 6, CAPTION_GAP = 5,
        BUTTON_W = 195, BUTTON_H = 51, BUTTON_GAP = 18, BUTTON_FONT = Config.FONT.LG, BUTTON_FROM_BOTTOM = 75,
        SCROLL_STEP = 60,
    },
    MASK = {
        COLUMNS = 3, BUTTON_W = 225, BUTTON_H = 48, GAP = 12, PAD = 24, HEADER_H = 150, FOOTER_H = 84,
        TITLE_FONT = Config.FONT.H2, TITLE_Y = 21, HINT_FONT = Config.FONT.LG, HINT_Y = 66, GRID_Y = 114, BUTTON_FONT = Config.FONT.LG,
        CONFIRM_W = 210, CONFIRM_H = 51, CONFIRM_FROM_BOTTOM = 69, CONFIRM_FONT = Config.FONT.XL,
    },
    ANNOUNCE = {
        WIDTH = 780, HEADER_H = 150, FOOTER_H = 36, MAX_RESULTS = 12, ROW_PITCH = 45, ROW_H = 42,
        MIN_QUERY = 2, SEARCH_LIMIT = 300, RADIUS = 6, PAD = 30,
        TITLE_FONT = Config.FONT.H2, TITLE_PAD = 24, TITLE_Y = 18,
        INPUT_Y = 69, INPUT_H = 45, INPUT_FONT = Config.FONT.XL, INPUT_TEXT_X = 12, INPUT_TEXT_Y = 9,
        ROWS_Y = 129, ROW_FONT = Config.FONT.LG, ROW_TEXT_X = 12, ROW_TEXT_Y = 7,
    },
}

----------------------------------------------------------------------------------------------
-- Menu, lobby, network defaults and deck selection
----------------------------------------------------------------------------------------------

Config.MENU = {
    TITLE_FONT = Config.FONT.TITLE, TITLE_Y = 180, SUBTITLE_FONT = Config.FONT.XXL, SUBTITLE_Y = 288,
    BUTTON_W = 480, BUTTON_H = 81, BUTTON_Y = 405, BUTTON_PITCH = 105, BUTTON_FONT = Config.FONT.H2,
}

Config.LOBBY = {
    TITLE_FONT = Config.FONT.HERO, TITLE_Y = 225, TEXT_MARGIN = 300,
    STATUS_FONT = Config.FONT.H3, STATUS_Y = 390,
    ADDRESS_FONT = Config.FONT.XL, ADDRESS_Y = 480,
    OTHER_ADDRESSES_FONT = Config.FONT.MD, OTHER_ADDRESSES_Y = 519,
    DOTS_PER_SECOND = 2, DOTS_MAX = 4, DOTS_Y = 540,
    BUTTON_W = 300, BUTTON_H = 72, BUTTON_Y = 660, BUTTON_FONT = Config.FONT.H3,
}

Config.NET = {
    CONFIG_FILE = "network.cfg",
    DEFAULT_ADDRESS = "127.0.0.1",
    HOST_PORT = 9955, -- port used when hosting and the port field is left empty
    JOIN_PORT = 7911, -- port used when joining and the port field is left empty
    ADDRESS_FILTER = "[%w%.%-:]", -- characters accepted in the host address field
    PORT_MAX_DIGITS = 5,
    FIELD_MAX_LENGTH = 64,
}

Config.DECKSELECT = {
    ROW_H = 60, PANEL_Y = 195, PANEL_ALPHA = 0.9,
    HEADING_FONT = Config.FONT.H2, HEADING_X = 24, HEADING_Y = 210,
    TITLE_FONT = Config.FONT.HERO, TITLE_Y = 54, SUBTITLE_FONT = Config.FONT.XL, SUBTITLE_Y = 126,
    EMPTY_FONT = Config.FONT.XXL, EMPTY_Y = 450,
    LEFT_X = 240, RIGHT_X = 1020,
    LIST = {
        W = 660, H = 690, ROW_X = 18, ROW_Y = 264, ROW_W = 624, ROW_GAP = 6, BOTTOM = 870, ROW_RADIUS = 8,
        NAME_FONT = Config.FONT.XL, TEXT_X = 15, NAME_Y = 12, INFO_FONT = Config.FONT.MD, INFO_Y = 15, MISSING_X = 260,
    },
    FIELDS = {
        PANEL_W = 660, PANEL_H = 360, PAD = 24, Y = 300, PITCH = 96, W = 612, H = 51,
        LABEL_FONT = Config.FONT.LG, LABEL_OFFSET = 30, RADIUS = 6,
        VALUE_FONT = Config.FONT.XXL, TEXT_X = 12, TEXT_Y = 10, NOTE_FONT = Config.FONT.MD, NOTE_GAP = 12,
    },
    START_W = 330, START_H = 72, START_Y = 930, START_FONT = Config.FONT.H2,
    BACK = { X = 45, Y = 990, W = 150, H = 54, FONT = Config.FONT.XL },
    PROBLEM_FONT = Config.FONT.LG, PROBLEM_Y = 1015,
}

----------------------------------------------------------------------------------------------
-- Deck editor (src/scenes/deckedit.lua). Positions follow deckedit.png (1920x1080).
----------------------------------------------------------------------------------------------

Config.DECKEDIT = {
    NEW_DECK_NAME = "New Deck",
    SEARCH_LIMIT = 500,
    FILTER_SCAN_LIMIT = 10000, -- with "hide cards with no image", this many database matches are checked for a picture
    NAME_MAX_LENGTH = 40,
    STATUS_SECONDS = 5,
    DOUBLE_CLICK_SECONDS = 0.35,

    TITLE_FONT = 34, TITLE_OUTLINE = 2, -- panel titles ("Database", "Main Deck", ...)
    FIELD_PAD = 14,                     -- text padding inside the search box and the deck name box
    BUTTON_RADIUS = 14, BUTTON_DISABLED_ALPHA = 0.5, BUTTON_HOVER_TINT = 0.12,
    NAME_RADIUS = 10, NAME_BORDER = 3,

    PREVIEW = {
        X = 0, Y = 0, W = 526, H = 1080, RADIUS = 50, PAD = 15,
        HINT_FONT = Config.FONT.LG, HINT_Y = 500,
        NAME_FONTS = { 32, 28, 24, 20, 16 }, NAME_Y = 10, NAME_H = 44, -- the first size that fits is used
        IMAGE_X = 51, IMAGE_Y = 59, IMAGE_W = 437, IMAGE_H = 633,
        DESC_Y = 705, DESC_FONTS = { 20, 18, 16, 14 }, DESC_BOTTOM_MARGIN = 10,
    },

    DB = {
        PANEL_X = 535, PANEL_Y = 32, PANEL_W = 695, PANEL_H = 687, BORDER = 10, RADIUS = 20,
        VIEW_X = 545, VIEW_Y = 42, VIEW_W = 675, VIEW_H = 664, -- the area the grid scrolls in
        GRID_X = 551, GRID_Y = 45, COLUMNS = 6, CARD_W = 105, CARD_H = 153, PITCH_X = 112.4, PITCH_Y = 157,
        FRAME_MARGIN = 2, FRAME_WIDTH = 3,
        SCROLL_STEP = 80,
        SCROLLBAR_X = 1213, SCROLLBAR_W = 15, SCROLLBAR_INSET = 22, SCROLLBAR_MIN_THUMB = 40,
        SCROLLBAR_RADIUS = 7, SCROLLBAR_GRAB = 6,
        TITLE_X = 553, TITLE_Y = 18,
        COUNT_FONT = Config.FONT.XL, COUNT_RIGHT = 1226, COUNT_W = 200, COUNT_Y = 4,
    },

    SEARCH = {
        RECT = { x = 540, y = 727, w = 685, h = 66 }, RADIUS = 12, BORDER = 3, FONT = Config.FONT.LP,
        -- check boxes under the search box, one per row; each box sits right after its label,
        -- and clicking the label or the box toggles it
        LABEL_FONT = Config.FONT.LG, LABEL_X = 540, FIRST_LABEL_Y = 797, ROW_PITCH = 30,
        CHECKBOX = { w = 22, h = 22, dy = -1, radius = 3, border = 2, gap = 2, label_gap = 10 },
        CHECK_HIT_DY = -3, CHECK_HIT_H = 28,
    },

    BUTTONS = {
        REMOVE = { x = 966, y = 858, w = 133, h = 79 },
        ADD = { x = 1120, y = 858, w = 134, h = 79 },
        SAVE = { x = 965, y = 964, w = 290, h = 87 },
        NAME = { x = 1272, y = 964, w = 612, h = 87 },
        BACK = { x = 1818, y = 2, w = 96, h = 22, FONT = Config.FONT.SM },
        SMALL_FONT = 26, BIG_FONT = Config.FONT.HERO,
    },

    INFO = {
        X = 534, Y = 928, W = 420, FONT = Config.FONT.MD,
        STATUS_X = 540, STATUS_Y = 884, STATUS_W = 420, STATUS_FONT = Config.FONT.LG,
    },

    -- dragging cards (database <-> decks, and inside the decks)
    DRAG = {
        THRESHOLD = 6,            -- pixels the mouse must move with the button down before a click becomes a drag
        GHOST_ALPHA = 0.85, GHOST_SHADOW = 8,
        SHRINK_TIME = 0.12,       -- a card taken from the database shrinks to deck size
        RETURN_TIME = 0.18,       -- a cancelled card flies back
        SOURCE_ALPHA = 0.3,       -- the slot a deck card was lifted from
        OUTLINE = 4, MARKER_W = 4, MARKER_MARGIN = 2,
        REMOVE_LABEL = "Drop here to remove", REMOVE_LABEL_Y = 10,
    },

    -- Main / Extra / Side Deck panels on the right
    DECK_COLUMNS = 10,
    CENTER_PARTIAL_ROWS = true, -- centre a last row that is not full, as in the mockup
    SECTIONS = {
        { id = "main", label = "Main Deck", max = 60, y = 29, h = 535, rows = 6 },
        { id = "extra", label = "Extra Deck", max = 15, y = 555, h = 194, rows = 2 },
        { id = "side", label = "Side Deck", max = 15, y = 739, h = 195, rows = 2 },
    },
    RIGHT = {
        X = 1268, W = 620, RADIUS = 20, BORDER = 10,
        CARDS_X = 1284, CARDS_DY = 16, CARD_W = 56, CARD_H = 82, PITCH_X = 59.3, PITCH_Y = 84,
        FRAME_MARGIN = 1, FRAME_WIDTH = 2,
        TITLE_X = 1284, TITLE_DY = -12, COUNT_FONT = Config.FONT.XL, COUNT_DY = -5, COUNT_RIGHT = 16,
        SCROLL_INSET = 6, SCROLL_MIN = 20, SCROLL_W = 6, SCROLL_RIGHT = 3,
    },

    -- deck list shown before a deck is opened
    SELECT = {
        TITLE_FONT = Config.FONT.HERO, TITLE_Y = 54, SUBTITLE_FONT = Config.FONT.XL, SUBTITLE_Y = 126,
        PANEL = { X = 240, Y = 195, W = 1440, H = 700, ALPHA = 0.9 },
        EMPTY_FONT = Config.FONT.XXL, EMPTY_X = 280, EMPTY_Y = 450, EMPTY_W = 1360,
        ROW_X = 270, ROW_Y = 225, ROW_PITCH = 68, ROW_W = 1380, ROW_H = 60, ROW_BOTTOM = 865, ROW_RADIUS = 7,
        NAME_FONT = Config.FONT.XL, TEXT_X = 18, NAME_Y = 15, INFO_FONT = Config.FONT.MD, INFO_Y = 17,
        COUNTS_X = 650, COUNTS_W = 500, MISSING_X = 950, MISSING_W = 400,
        CREATE = { X = 270, Y = 920, W = 260, H = 64, FONT = Config.FONT.XXL },
        BACK = { X = 45, Y = 990, W = 150, H = 54, FONT = Config.FONT.XL },
    },
}

----------------------------------------------------------------------------------------------
-- Developer tools (main.lua)
----------------------------------------------------------------------------------------------

Config.DEV = {
    SCREENSHOT_FILE = "shot.png",
    SCREENSHOT_CAPTURE_FRAME = 3, -- frame on which the screenshot is taken
    SCREENSHOT_QUIT_FRAME = 8,    -- frame on which the game quits afterwards
    SMOKE_STEPS = 300, NETTEST_STEPS = 600, NETSHOT_STEPS = 60, UISIM_STEPS = 500,
    -- Action debugging: every idle / battle request appends the commands the core offered (and the board slot each one
    -- was matched to) to ACTION_LOG in the save folder. F3 in a duel shows the same list on screen.
    LOG_ACTIONS = true, ACTION_LOG = "debug_actions.log", DEBUG_KEY = "f3",
}

return Config
