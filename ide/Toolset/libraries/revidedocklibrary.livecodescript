script "revIDEDockLibrary"
/*
Docked layout for the IDE (experimental).

When the "ideDockedLayout" preference is true:

- the toolbar under the menubar runs the full width of the screen and gains
  the Pointer and Browse tools plus one button per group of tools (Buttons,
  Fields, Controls, Widgets, Vectors, Paint). A group button opens a
  popover listing that group's tools;
- the Tools palette is closed, since the toolbar replaces it;
- the Project Browser, the property inspector and the Message Box are laid
  out as panes on the right and along the bottom of the screen, without
  title bars;
- the space left over is kept for the stacks being worked on (it is what a
  zoomed stack fills).

The palettes stay ordinary stacks, so nothing in them changes and turning the
preference off puts everything back where it was.

All pane placement goes through __dockPlace. That is the one handler to change
if the engine later lets a stack be attached to another stack's window.
*/

constant kDockPreference = "ideDockedLayout"
constant kDockPanesPreference = "ideDockPanesHidden"
constant kDockDetachedPreference = "ideDockDetached"
# The least the column is given. The inspector and the Project Browser
# each say how narrow they can go (see __layout) and the column widens to
# suit; the browser leaves its align icons out of its footer while docked
# so that it does not force the column wide.
constant kDockRightWidth = 300
constant kDockGap = 1
constant kDockStagingShift = 4000
constant kDockDividerHeight = 6
constant kDockDividerStack = "revIDEDockDivider"
constant kDockDividerPreference = "ideDockDivider"
# The dividers at the left of the column and above the Message Box.
constant kDockColumnDividerStack = "revIDEDockDividerColumn"
constant kDockColumnPreference = "ideDockColumnWidth"
constant kDockMessageDividerStack = "revIDEDockDividerMessage"
constant kDockMessagePreference = "ideDockMessageHeight"
constant kDockMinMessageHeight = 80
constant kDockMinWell = 300
constant kDockMinPaneHeight = 140
constant kDockTitleBarHeight = 30
constant kInspectorPrefix = "revPropertyInspector"

# The Script Editor as a pane: see "Script Editor" below.
constant kDockScriptPreference = "ideDockScriptEditor"
constant kDockScriptPanesStack = "revSEDockPanes"
# The divider between the Message Box and the script panes, and how much
# of the strip the Message Box has (a fraction of its width).
constant kDockStripDividerStack = "revIDEDockDividerStrip"
constant kDockStripPreference = "ideDockStripSplit"
constant kDockMinStripPane = 220
constant kDockScriptPanesHeight = 109

constant kToolbarGroup = "dockTools"
constant kToolbarButtonHeight = 43
constant kToolbarMinButtonWidth = 52
constant kToolbarPadding = 10
constant kToolbarDividerWidth = 2
constant kToolbarDividerHeight = 41
constant kToolbarToolGroups = "buttons,fields,controls,widgets,vectors,paint"

constant kPopoverStack = "revIDEDockToolsPopover"
constant kToolsScriptStack = "revIDEDockToolsScript"
constant kLineSizeMenu = "dockLineSizeMenu"
constant kDragStack = "revDragControl"
constant kDragThreshold = 8
constant kPopoverColumns = 3
constant kPopoverCellWidth = 96
constant kPopoverCellHeight = 62
constant kPopoverMargin = 8
constant kPopoverTopMargin = 16
constant kPopoverScrollStep = 30
constant kPopoverMaxHeight = 390
# How long after a popover closes its stack may still be closed again by
# the system: see __popoverStack.
constant kPopoverSettle = 1000

local sLayingOut
local sWellRect
local sDecorationsA

# What a docked pane or divider has for decorations: no title bar, and no
# window shadow either. Each pane is a window of its own, and with a shadow
# round every one they do not read as a single panel.
constant kDockDecorations = "noshadow"
local sColumnWidth
local sPopoverClosedAt
local sPopoverStack
local sHiddenForRun
local sDividerFraction
local sColumnWanted
local sMessageWanted
local sOptionColorsA
local sLineSizesA
local sDraggedOut
local sPopoverBuiltA
local sAboutToShow
local sStagingPanes
# True once the user has closed the docked Project Browser (Tools menu or
# its key), until it is opened again. It is not brought back meanwhile.
local sBrowserClosedByUser
# True once the user has opened the docked Project Browser with no stack of
# their own open, until they close it. It is not taken away meanwhile.
local sBrowserOpenedByUser
local sScriptPanesReady
local sScriptPanesForError
local sScriptPanesShown
local sStripFraction, sStripLeft, sStripRight

on extensionInitialize
   if the target is me then
      insert the script of me into back
   end if
end extensionInitialize

on extensionFinalize
   if the target is me then
      remove the script of me from back
   end if
end extensionFinalize

################################################################################
# Locking messages without disturbing the caller
################################################################################

# "lock messages" is a single switch, not a count: an "unlock messages" here
# would switch messages back on for whoever called us, even if they had
# locked them. The inspector opens its window with messages locked and calls
# into this library while it does; having them switched back on under it
# made it fail. So this library locks and unlocks through these two, which
# put the switch back the way they found it.
local sLockDepth, sLockWasOn

private command __lockMessages
   if the lockMessages is false or sLockDepth is not a number then
      # Nothing of ours is in force (or it was cut short by an error).
      put 0 into sLockDepth
   end if
   if sLockDepth is 0 then
      put the lockMessages into sLockWasOn
   end if
   add 1 to sLockDepth
   lock messages
end __lockMessages

private command __unlockMessages
   if sLockDepth is not a number or sLockDepth < 1 then
      exit __unlockMessages
   end if
   subtract 1 from sLockDepth
   if sLockDepth is 0 then
      set the lockMessages to sLockWasOn
   end if
end __unlockMessages

################################################################################
# Escape returns to the pointer tool
################################################################################

# After drawing or painting, the drawing tool stays chosen, and the only way
# back to selecting and moving things was to click the pointer tool. Escape
# now does the same. It applies in either layout, and is passed on so that
# anything else that uses Escape still gets it.
on escapeKey
   if the tool is not "browse tool" and the tool is not "pointer tool" then
      revIDESetTool "pointer tool"
   end if
   
   # A way out of a modal stack. Setting a stack's style to modal in the
   # inspector makes its window modal there and then, and a modal window
   # blocks everything else in the IDE, including the inspector it would
   # have to be set back from. Escape puts the stack back in an ordinary
   # window for editing. Its style stays modal, so it still opens as a
   # modal dialog when it is used.
   local tStackName
   put revTargetStack(the long id of the target) into tStackName
   if tStackName is not empty and there is a stack tStackName then
      if the mode of stack tStackName is 5 and not revIDEStackNameIsIDEStack(tStackName) then
         toplevel stack tStackName
      end if
   end if
   pass escapeKey
end escapeKey

################################################################################
# Switching
################################################################################

/**
Returns true if the IDE is using the docked layout.
*/
function revIDEDockIsOn
   return revIDEGetPreference(kDockPreference) is true
end revIDEDockIsOn

/**
Returns the rect, in screen coordinates, left free for the user's stacks.
Empty when the docked layout is off or has not been laid out yet.
*/
function revIDEDockWellRect
   if not revIDEDockIsOn() then return empty
   return sWellRect
end revIDEDockWellRect

command revIDEDockToggle
   revIDEDockSet not revIDEDockIsOn()
end revIDEDockToggle

/**
Turns the docked layout on or off.

pOn (boolean): true for the docked layout, false for the floating palettes.
*/
command revIDEDockSet pOn
   local tStack, tTools
   put revIDEPaletteToStackName("tools") into tTools

   if pOn is true then
      if not revIDEDockIsOn() then
         # Remember where the floating palettes were. This has to happen
         # before the preference is set: once it is, rects are not stored.
         repeat for each line tStack in tTools & return & __dockedStacks()
            if __isShowing(tStack) and not (tStack begins with kInspectorPrefix) then
               revIDESetPaletteRectPreference tStack
            end if
         end repeat
      end if
      revIDESetPreference kDockPreference, true
      __hidePanesInBackground true
      __closeToolsPalette
      if revIDEDockFrameIsOn() then
         __frameOpen
         __frameMenubarHome
      end if
      __relayoutMenubar
      revIDEDockEnsurePanes
      revIDEDockLayout
      __fitUserStacks
      __recolourBrowser
      __refreshPaneFrames
   else
      __closePopover
      __showPanesHiddenForRun
      revIDESetPreference kDockPreference, false
      __hidePanesInBackground false
      put empty into sWellRect
      put empty into sColumnWidth
      __closeDivider
      __closeDivider kDockColumnDividerStack
      __closeDivider kDockMessageDividerStack
      __closeDivider kDockStripDividerStack
      __releaseScriptEditors
      __frameClose
      __frameMenubarHome
      __relayoutMenubar
      repeat for each line tStack in __dockedStacks()
         if there is not a stack tStack then next repeat
         __restoreDecorations tStack
         __restorePaneMode tStack
         if tStack begins with kInspectorPrefix then next repeat
         if the mode of stack tStack is not 0 then
            revIDEPositionPalette tStack
         end if
      end repeat
      if not __isShowing(tTools) then
         revIDEOpenPalette "tools"
      end if
      ideSetWindowBoundingRect
      __recolourBrowser
      __refreshPaneFrames
   end if
end revIDEDockSet

# On Linux a palette is kept above every window on the screen, those of
# other applications included, so the panes covered the edges of whatever
# application was in front. The engine hides palettes while another
# application is in front if "the hidePalettes" is set (as it is on macOS
# by default), so it is set while the layout is on and put back after.
local sHidePalettesWas

private command __hidePanesInBackground pOn
   if the platform is not "Linux" then exit __hidePanesInBackground
   if pOn then
      if sHidePalettesWas is empty then
         put the hidePalettes into sHidePalettesWas
      end if
      set the hidePalettes to true
   else if sHidePalettesWas is not empty then
      set the hidePalettes to sHidePalettesWas
      put empty into sHidePalettesWas
   end if
end __hidePanesInBackground

# The panes' headers have a detach button only while the layout is on, so
# they are drawn again when it is switched.
private command __refreshPaneFrames
   local tStack
   repeat for each line tStack in __dockedStacks()
      if there is a stack tStack and the mode of stack tStack is not 0 then
         dispatch "generateFrame" to stack tStack
      end if
   end repeat
end __refreshPaneFrames

# The Project Browser's list colours depend on whether it is docked, so
# have it apply them again and redraw when the layout is switched.
private command __recolourBrowser
   local tBrowser
   put revIDEPaletteToStackName("project browser") into tBrowser
   if there is a stack tBrowser and the mode of stack tBrowser is not 0 then
      dispatch "hxtApplyAppearance" to stack tBrowser
      dispatch "refreshProjectView" to stack tBrowser
   end if
end __recolourBrowser

/**
Lays the open palettes out as panes. Does nothing when the docked layout is
off, so it is safe to call from anywhere a palette opens, closes or resizes.

pWhen (optional): "startup" when called as the IDE finishes launching. The
Tools palette the IDE has just restored is closed then.
*/
command revIDEDockLayout pWhen
   if not revIDEDockIsOn() then exit revIDEDockLayout
   if sLayingOut is true then exit revIDEDockLayout
   put true into sLayingOut

   local tError, tOldWell
   put sWellRect into tOldWell
   try
      if pWhen is "startup" then
         __hidePanesInBackground true
         __closeToolsPalette
         __relayoutMenubar
         send "revIDEDockEnsurePanes" to me in 500 milliseconds
      end if
      # EXPERIMENT: the frame window is there before anything is placed,
      # since everything is placed inside it.
      if revIDEDockFrameIsOn() and revIDEDockFrameRect() is empty then
         __frameOpen
         __frameMenubarHome
      end if
      __layout
      # A pane that grew (the inspector, usually) may now cover a stack.
      if tOldWell is not empty and sWellRect is not tOldWell then
         __fitUserStacks
      end if
   catch tError
      put false into sLayingOut
      throw tError
   end try

   put false into sLayingOut
   revIDEDockFrameAttach
   __keepEditorInFront
end revIDEDockLayout

# The docked Script Editor, while it shows, is in front of the stacks being
# worked on: it is hidden (Code) to get at them. A stack can come forward
# without being asked, as when the Message Box closes.
private command __keepEditorInFront
   local tEditor, tStack
   put __scriptEditorStack() into tEditor
   if tEditor is empty then exit __keepEditorInFront
   repeat for each line tStack in the openStacks
      if tStack is tEditor then exit __keepEditorInFront
      if the mode of stack tStack is not 1 then next repeat
      if not the visible of stack tStack then next repeat
      if revIDEStackIsPartOfIDE(tStack) then next repeat
      # A stack is in front of it.
      go stack tEditor
      exit __keepEditorInFront
   end repeat
end __keepEditorInFront

/**
Returns true if the named stack is one the docked layout places as a pane.
*/
function revIDEDockManages pStackName
   if __paneKey(pStackName) is empty then return false
   return not revIDEDockIsDetached(pStackName)
end revIDEDockManages

################################################################################
# EXPERIMENT: one frame window (macOS only)
################################################################################

# With the frame on, the toolbar, the panes and the user's stacks are child
# windows of one ordinary window, "the frame": they move with it, hide with
# it, and the system (Mission Control, Stage Manager) shows them as one
# window. The layout is the same as ever, but worked out inside the frame
# instead of the screen: revIDEStackScreenRect gives the frame's rect for
# the menubar while the frame is showing, and everything follows from that.
#
# The windows are attached by a small LCB library (dockframe/), because the
# engine has no way yet to say that one stack's window is a child of
# another's. The engine also lets a child go whenever it is hidden or
# minimised, so they are attached again after every layout.

constant kDockFramePreference = "ideDockFrame"
constant kDockFrameRectPreference = "ideDockFrameRect"
constant kDockFrameStack = "revIDEDockFrame"
constant kDockFrameModule = "com.hyperxtalk.ide.dockframe"
# The frame's title bar is outside its rect: its height on macOS, and what
# is taken for it elsewhere until the frame is open and can be measured.
constant kDockFrameTitleBar = 28
constant kDockFrameMinWidth = 900
constant kDockFrameMinHeight = 520
local sFrameModule

/**
Returns true if the frame window can be used here: macOS, and the library
that attaches the windows has been built.
*/
function revIDEDockFrameAvailable
   if sFrameModule is empty then
      put "missing" into sFrameModule
      # One library for each platform, with the same handlers.
      local tModule, tFile, tBuilt
      switch the platform
         case "MacOS"
            put kDockFrameModule into tModule
            put "module.lcm" into tBuilt
            break
         case "Win32"
            put kDockFrameModule & ".win" into tModule
            put "module-win.lcm" into tBuilt
            break
         case "Linux"
            put kDockFrameModule & ".linux" into tModule
            put "module-linux.lcm" into tBuilt
            break
         default
            return false
      end switch
      if tModule is among the lines of the loadedExtensions then
         put "loaded" into sFrameModule
      else
         put the filename of me into tFile
         set the itemDelimiter to "/"
         put "dockframe/" & tBuilt into the last item of tFile
         if there is a file tFile then
            load extension from file tFile
            if tModule is among the lines of the loadedExtensions then
               put "loaded" into sFrameModule
            end if
         end if
      end if
   end if
   return sFrameModule is "loaded"
end revIDEDockFrameAvailable

# On macOS a window attached to the frame is moved with it by the system.
# Elsewhere it only stays in front of the frame and is minimised with it,
# and the layout carries it when the frame moves: see __frameCarry.
private function __frameCarries
   return the platform is not "MacOS"
end __frameCarries

# Whether the toolbar has a title bar of its own, lying over the frame's:
# it is then the one the frame is moved by. On Windows always. On Linux
# only while the frame's background is hidden: the frame's title bar is
# then unseen with the rest of it (a window manager draws no title bar
# over a window whose content is see-through). While the background
# shows, the frame's own title bar is seen, with the system's maximise
# button, and the toolbar has none.
private function __frameToolbarHasBar
   if the platform is "MacOS" then return false
   if the platform is "Win32" then return true
   return revIDEDockFrameIsHidden()
end __frameToolbarHasBar

/**
The decorations the toolbar is to have where it is not macOS.
*/
function revIDEDockFrameToolbarDecorations
   if the platform is "Win32" or __frameToolbarHasBar() then return "default"
   if not revIDEDockFrameIsOn() or there is not a stack kDockFrameStack then return "default"
   return empty
end revIDEDockFrameToolbarDecorations

# On Linux: gives the toolbar its title bar, or takes it away.
private command __frameToolbarBar
   if the platform is "MacOS" or the platform is "Win32" then exit __frameToolbarBar
   local tMenuBar, tWant
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is not a stack tMenuBar or the mode of stack tMenuBar is 0 then exit __frameToolbarBar
   put revIDEDockFrameToolbarDecorations() into tWant
   if the decorations of stack tMenuBar is not tWant then
      __lockMessages
      set the decorations of stack tMenuBar to tWant
      __unlockMessages
   end if
end __frameToolbarBar

# The height of the frame's title bar, which is outside its rect.
private function __frameTitleBar
   if the platform is "MacOS" then return kDockFrameTitleBar
   if there is a stack kDockFrameStack and the mode of stack kDockFrameStack is not 0 then
      local tHeight
      put the top of stack kDockFrameStack - item 2 of the effective rect of stack kDockFrameStack into tHeight
      if tHeight > 0 then return tHeight
   end if
   return kDockFrameTitleBar
end __frameTitleBar

/**
Returns true if the docked layout is on and is to be kept in one frame
window.
*/
function revIDEDockFrameIsOn
   if not revIDEDockIsOn() then return false
   if revIDEGetPreference(kDockFramePreference) is not true then return false
   return revIDEDockFrameAvailable()
end revIDEDockFrameIsOn

/**
Returns the rect of the frame window, or empty if it is not showing. This is
the area the docked layout fills in place of the screen.
*/
# On Windows: the frame's rect when it was last at rest, and the rect the
# layout is to go by while an edge is dragged.
local sFrameRestRect, sFrameLiveRect, sFrameEdgeDrag
local sFrameDragKind
local sFrameRealScale

function revIDEDockFrameRect
   if there is not a stack kDockFrameStack then return empty
   if the mode of stack kDockFrameStack is 0 then return empty
   if not the visible of stack kDockFrameStack then return empty
   # While its left or top edge is dragged on Windows: see
   # revIDEDockFrameResized.
   if sFrameLiveRect is not empty then return sFrameLiveRect
   return the rect of stack kDockFrameStack
end revIDEDockFrameRect

/**
The area the toolbar and the panes fill: the frame window's content, and,
while its background is hidden, its title bar too, which is not seen then.
Not where the toolbar has a title bar of its own (Windows and Linux): that
one lies over the frame's whether the frame is seen or not.
*/
function revIDEDockFrameLayoutRect
   local tRect
   put revIDEDockFrameRect() into tRect
   if tRect is not empty and revIDEDockFrameIsHidden() and not __frameCarries() then
      subtract __frameTitleBar() from item 2 of tRect
   end if
   return tRect
end revIDEDockFrameLayoutRect

/**
Whether the frame window's background is hidden: the desktop shows between
the panes, and a click there goes to what is behind. The window then has no
title bar, so it stays where it is until the background is shown again.
*/
function revIDEDockFrameIsHidden
   if not revIDEDockFrameCanHide() then return false
   return revIDEGetPreference("ideDockFrameHidden") is true
end revIDEDockFrameIsHidden

/**
Whether the frame's background can be hidden here.
*/
function revIDEDockFrameCanHide
   return true
end revIDEDockFrameCanHide

command revIDEDockToggleFrameHidden
   if not revIDEDockFrameCanHide() then exit revIDEDockToggleFrameHidden
   revIDESetPreference "ideDockFrameHidden", not revIDEDockFrameIsHidden()
   __frameApplyHidden
end revIDEDockToggleFrameHidden

private command __frameApplyHidden
   if there is not a stack kDockFrameStack then exit __frameApplyHidden
   if the mode of stack kDockFrameStack is 0 then exit __frameApplyHidden
   if not revIDEDockFrameCanHide() then exit __frameApplyHidden
   local tHidden
   put revIDEDockFrameIsHidden() into tHidden
   # Not on Windows: changing the blendLevel has the engine make the window
   # anew there, and Windows destroys every window that the old one owned,
   # which is all of the IDE's. The module makes it see-through instead.
   if the platform is not "Win32" then
      if tHidden then
         set the blendLevel of stack kDockFrameStack to 100
      else
         set the blendLevel of stack kDockFrameStack to 0
      end if
   end if
   revDockFrameClickThrough the windowId of stack kDockFrameStack, tHidden
   __frameToolbarBar
   # The toolbar moves up over the title bar, or back down below it.
   if revIDEDockIsOn() then
      __frameMenubarHome
      __relayoutMenubar
      revIDEDockLayout
   end if
end __frameApplyHidden

command revIDEDockToggleFrame
   revIDEDockSetFrame not revIDEDockFrameIsOn()
end revIDEDockToggleFrame

/**
Turns the frame window on or off. Turning it on turns the docked layout on
too.
*/
command revIDEDockSetFrame pOn
   if pOn is true then
      if not revIDEDockFrameAvailable() then exit revIDEDockSetFrame
      revIDESetPreference kDockFramePreference, true
      if not revIDEDockIsOn() then
         revIDEDockSet true
         exit revIDEDockSetFrame
      end if
      __frameOpen
   else
      revIDESetPreference kDockFramePreference, false
      __frameClose
   end if
   if revIDEDockIsOn() then
      __frameMenubarHome
      __relayoutMenubar
      revIDEDockLayout
      __fitUserStacks
   end if
end revIDEDockSetFrame

# The toolbar goes at the top left of the area being filled: the frame's,
# or the screen's.
private command __frameMenubarHome
   local tMenuBar, tArea
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is not a stack tMenuBar or the mode of stack tMenuBar is 0 then exit __frameMenubarHome
   put revIDEStackScreenRect(tMenuBar, true) into tArea
   if tArea is "0,0,0,0" then exit __frameMenubarHome
   if the topLeft of stack tMenuBar is not item 1 to 2 of tArea then
      set the topLeft of stack tMenuBar to item 1 to 2 of tArea
   end if
end __frameMenubarHome

private function __frameColor
   # The IDE theme's colour for it, if a theme is chosen (Theme Editor,
   # "Single window"); otherwise a neutral grey.
   local tColor
   put revIDEFrameColor() into tColor
   if tColor is not empty then return tColor
   if the systemAppearance is "dark" then
      return "58,60,66"
   end if
   return "214,216,220"
end __frameColor

private function __frameScript
   return "on resizeStack" & return & \
         "   revIDEDockFrameResized" & return & \
         "end resizeStack" & return & return & \
         "on moveStack" & return & \
         "   revIDEDockFrameMoved" & return & \
         "end moveStack" & return & return & \
         "on systemAppearanceChanged" & return & \
         "   revIDEDockFrameRecolor" & return & \
         "end systemAppearanceChanged" & return & return & \
         "on uniconifyStack" & return & \
         "   revIDEDockFrameChanged" & return & \
         "   revIDEDockFrameBelow" & return & \
         "end uniconifyStack" & return & return & \
         "on resumeStack" & return & \
         "   revIDEDockFrameResumed" & return & \
         "end resumeStack" & return & return & \
         "on mouseDown" & return & \
         "   revIDEDockFrameResumed" & return & \
         "end mouseDown" & return & return & \
         "on mouseUp" & return & \
         "   revIDEDockFrameResumed" & return & \
         "end mouseUp" & return & return & \
         "on mouseRelease" & return & \
         "   revIDEDockFrameResumed" & return & \
         "end mouseRelease" & return & return & \
         "on closeStackRequest" & return & \
         "   send" && quote & "revIDEDockSetFrame false" & quote && "to me in 0 milliseconds" & return & \
         "end closeStackRequest" & return
end __frameScript

# Returns pRect moved, and made smaller if need be, so that the frame and
# its title bar are wholly on a screen: the one its top left corner is on,
# or failing that screen pDefault. An empty or malformed rect gives the
# whole of that screen.
private function __frameFitToScreen pRect, pDefault
   local tScreen, tCandidate, tValid, tWidth, tHeight, tLeft, tTop, tIndex
   put (the number of items of pRect is 4) into tValid
   if tValid then
      repeat with tIndex = 1 to 4
         if item tIndex of pRect is not a number then put false into tValid
      end repeat
   end if
   if tValid then
      repeat for each line tCandidate in the working screenRects
         if item 1 of pRect >= item 1 of tCandidate and item 1 of pRect < item 3 of tCandidate \
               and item 2 of pRect >= item 2 of tCandidate and item 2 of pRect < item 4 of tCandidate then
            put tCandidate into tScreen
            exit repeat
         end if
      end repeat
   end if
   if tScreen is empty then put line pDefault of the working screenRects into tScreen
   if tScreen is empty then put line 1 of the working screenRects into tScreen
   if not tValid then
      return item 1 of tScreen, item 2 of tScreen + kDockFrameTitleBar, item 3 of tScreen, item 4 of tScreen
   end if
   
   put min(item 3 of pRect - item 1 of pRect, item 3 of tScreen - item 1 of tScreen) into tWidth
   put min(item 4 of pRect - item 2 of pRect, item 4 of tScreen - item 2 of tScreen - kDockFrameTitleBar) into tHeight
   put max(tWidth, kDockFrameMinWidth) into tWidth
   put max(tHeight, kDockFrameMinHeight) into tHeight
   put max(item 1 of tScreen, min(item 1 of pRect, item 3 of tScreen - tWidth)) into tLeft
   put max(item 2 of tScreen + kDockFrameTitleBar, min(item 2 of pRect, item 4 of tScreen - tHeight)) into tTop
   return tLeft, tTop, tLeft + tWidth, tTop + tHeight
end __frameFitToScreen

private command __frameOpen
   if not revIDEDockFrameAvailable() then exit __frameOpen
   if there is not a stack kDockFrameStack then
      __lockMessages
      reset the templateStack
      create invisible stack kDockFrameStack
      reset the templateStack
      set the mainStack of stack kDockFrameStack to the short name of me
      set the title of stack kDockFrameStack to "HyperXTalk"
      set the decorations of stack kDockFrameStack to "title,minimize,maximize,close"
      set the resizable of stack kDockFrameStack to true
      set the minWidth of stack kDockFrameStack to kDockFrameMinWidth
      set the minHeight of stack kDockFrameStack to kDockFrameMinHeight
      set the script of stack kDockFrameStack to __frameScript()
      # As with the dividers: created as a toplevel window, so closed and
      # opened again below as the kind wanted.
      close stack kDockFrameStack
      set the visible of stack kDockFrameStack to true
      __unlockMessages
   end if
   if the backgroundColor of stack kDockFrameStack is not __frameColor() then
      set the backgroundColor of stack kDockFrameStack to __frameColor()
   end if
   if the mode of stack kDockFrameStack is 0 then
      # Where it was last left, brought wholly onto the screen it is on;
      # otherwise the whole of the screen the toolbar is on.
      local tMenuBar, tRect, tIndex
      put revIDEPaletteToStackName("menubar") into tMenuBar
      put 1 into tIndex
      if there is a stack tMenuBar and the mode of stack tMenuBar is not 0 then
         put the screen of stack tMenuBar into tIndex
      end if
      put __frameFitToScreen(revIDEGetPreference(kDockFrameRectPreference), tIndex) into tRect
      set the rect of stack kDockFrameStack to tRect
      __lockMessages
      modeless stack kDockFrameStack
      __unlockMessages
      # The green button fills the screen (zoom) and does not take the
      # frame into a full-screen Space. There a stack cannot be let go of
      # while it is dragged (it drops out of sight), so it would drag at
      # the slow rate of an attached window. Set the preference
      # ideDockFrameFullScreen to true for real full screen all the same.
      if revIDEGetPreference("ideDockFrameFullScreen") is not true then
         revDockFrameZoomOnly the windowId of stack kDockFrameStack
      end if
      revDockFrameMakeMain the windowId of stack kDockFrameStack
      __frameApplyHidden
      put empty into sFrameCarriedRect
   end if
end __frameOpen

# The windows are let go first: closing the frame would take them with it.
private command __frameClose
   if there is not a stack kDockFrameStack then exit __frameClose
   __frameZoomBox false
   local tStack
   if sFrameModule is "loaded" then
      repeat for each line tStack in the openStacks
         if tStack is kDockFrameStack then next repeat
         if the mode of stack tStack is 0 or not the visible of stack tStack then next repeat
         revDockFrameDetach the windowId of stack tStack
      end repeat
   end if
   __lockMessages
   if the mode of stack kDockFrameStack is not 0 then
      close stack kDockFrameStack
   end if
   delete stack kDockFrameStack
   __unlockMessages
   __frameToolbarBar
end __frameClose

# The windows that belong to the frame: the toolbar, the docked panes and
# their dividers, the docked Script Editor, and the user's own stacks that
# are over the frame (one on another screen is left where it is).
private function __frameTakes pStack
   if pStack is revIDEPaletteToStackName("menubar") then return true
   if pStack begins with "revIDEDockDivider" then return true
   if pStack is kDockScriptPanesStack then return true
   if revIDEDockIsDockedEditor(pStack) then return true
   if revIDEDockManages(pStack) then return true
   if the mode of stack pStack is 1 and not revIDEStackNameIsIDEStack(pStack) then
      local tRect, tFrame
      put the rect of stack pStack into tRect
      put revIDEDockFrameRect() into tFrame
      return item 1 of tRect < item 3 of tFrame and item 3 of tRect > item 1 of tFrame \
            and item 2 of tRect < item 4 of tFrame and item 4 of tRect > item 2 of tFrame
   end if
   return false
end __frameTakes

/**
Attaches to the frame window every window that belongs to it and is not
attached already. Does nothing when there is no frame.
*/
# The stack the user is dragging, which is let go of meanwhile, and when
# the frame itself last moved with the mouse down: see __frameStackDragged.
# Declared here, above the first handler to use them.
local sFrameDragging, sFrameMovedAt
# For each of the user's stacks: the rect it had when it last sat clear of
# the toolbar, and whether it has since been made to fill the space between
# the panes. See revIDEDockFrameKeepInWell.
local sFrameRestoreRect, sFrameFilled
# Where the frame was when its windows were last carried: see __frameCarry.
local sFrameCarriedRect
local sFrameUnmaximisedRect
local sFrameZoomBoxSet
local sFrameMovePending

# Where the windows do not move with the frame (see __frameCarries): each
# time the frame has moved without changing size, every window attached to
# it is moved by as much. The toolbar and the panes are put in their exact
# places again by the layout once the frame is let go of.
private command __frameCarry pExcept
   if not __frameCarries() then exit __frameCarry
   local tRect, tDX, tDY, tFrameId, tStack, tWas
   put revIDEDockFrameRect() into tRect
   if tRect is empty or sFrameModule is not "loaded" then
      put empty into sFrameCarriedRect
      exit __frameCarry
   end if
   if sFrameCarriedRect is not empty \
         and item 3 of tRect - item 1 of tRect is item 3 of sFrameCarriedRect - item 1 of sFrameCarriedRect \
         and item 4 of tRect - item 2 of tRect is item 4 of sFrameCarriedRect - item 2 of sFrameCarriedRect then
      put item 1 of tRect - item 1 of sFrameCarriedRect into tDX
      put item 2 of tRect - item 2 of sFrameCarriedRect into tDY
      if tDX is not 0 or tDY is not 0 then
         put the windowId of stack kDockFrameStack into tFrameId
         put sLayingOut into tWas
         put true into sLayingOut
         repeat for each line tStack in the openStacks
            if tStack is kDockFrameStack or tStack is pExcept then next repeat
            if the mode of stack tStack is 0 or not the visible of stack tStack then next repeat
            if revDockFrameParent(the windowId of stack tStack) is not tFrameId then next repeat
            set the topLeft of stack tStack to the left of stack tStack + tDX, the top of stack tStack + tDY
         end repeat
         put tWas into sLayingOut
      end if
   end if
   put tRect into sFrameCarriedRect
end __frameCarry

/**
On Windows the engine orders the windows by its own list of stacks, in which
the frame goes to the front when it opens or is activated. Every window of
the frame that is not a palette (those are kept in front anyway) is raised
again, back to front, so that the frame is behind them all once more.
*/
command revIDEDockFrameBelow
   if the platform is not "Win32" then exit revIDEDockFrameBelow
   if revIDEDockFrameRect() is empty or sFrameModule is not "loaded" then exit revIDEDockFrameBelow
   local tFrameId, tStacks, tIndex, tStack, tTop
   put the windowId of stack kDockFrameStack into tFrameId
   put the openStacks into tStacks
   repeat with tIndex = the number of lines of tStacks down to 1
      put line tIndex of tStacks into tStack
      if tStack is kDockFrameStack then next repeat
      if the mode of stack tStack is 0 or the mode of stack tStack > 3 then next repeat
      if not the visible of stack tStack then next repeat
      if revDockFrameParent(the windowId of stack tStack) is not tFrameId then next repeat
      revDockFrameRaise the windowId of stack tStack
      put tStack into tTop
   end repeat
   # The panes too: once the frame has been the active window the engine has
   # it in front of them in its list, and puts it there again whenever it
   # next orders the windows. Then the stack that was in front is raised
   # once more, so that it and not a pane is the active window.
   repeat with tIndex = the number of lines of tStacks down to 1
      put line tIndex of tStacks into tStack
      if the mode of stack tStack < 4 or not the visible of stack tStack then next repeat
      if revDockFrameParent(the windowId of stack tStack) is not tFrameId then next repeat
      revDockFrameRaise the windowId of stack tStack
   end repeat
   if tTop is not empty then revDockFrameRaise the windowId of stack tTop
   revIDEDockFrameFloatPanes
end revIDEDockFrameBelow

/**
Sent by the frame window when it becomes the active window, which on Windows
puts it in front of its own windows. They are raised again, but not while
the mouse button is held: raising them makes one of them the active window,
and that ends a resize of the frame that the press has just begun. Until the
button is let go they are only put in front, as they are.
*/
command revIDEDockFrameResumed
   if the platform is not "Win32" then exit revIDEDockFrameResumed
   if revIDEDockFrameRect() is empty or sFrameModule is not "loaded" then exit revIDEDockFrameResumed
   if the mouse is down then
      if "revIDEDockFrameResumed" is not in the pendingMessages then
         send "revIDEDockFrameResumed" to me in 100 milliseconds
      end if
      # Windows that are in the right order are left alone: putting them in
      # front again makes them flicker, all through a resize of the frame.
      __frameFloatAll
      exit revIDEDockFrameResumed
   end if
   revIDEDockFrameBelow
   # The system can still be re-ordering the windows after the click: they
   # are gone over once more when it has finished.
   if "revIDEDockFrameBelowAgain" is not in the pendingMessages then
      send "revIDEDockFrameBelowAgain" to me in 400 milliseconds
   end if
end revIDEDockFrameResumed

/**
On Windows: puts every window of the frame in front of it again, as it is
and without activating it, and the panes in front of the others. Nothing is
touched if they are in that order already.
*/
private command __frameFloatAll pRelist
   if the platform is not "Win32" then exit __frameFloatAll
   if revIDEDockFrameRect() is empty or sFrameModule is not "loaded" then exit __frameFloatAll
   if __frameOrderIsRight() then exit __frameFloatAll
   local tFrameId, tStacks, tIndex, tStack, tOwned
   put the windowId of stack kDockFrameStack into tFrameId
   put the openStacks into tStacks
   repeat with tIndex = the number of lines of tStacks down to 1
      put line tIndex of tStacks into tStack
      if tStack is kDockFrameStack then next repeat
      if the mode of stack tStack is 0 or the mode of stack tStack > 3 then next repeat
      if not the visible of stack tStack then next repeat
      if revDockFrameParent(the windowId of stack tStack) is not tFrameId then next repeat
      put tStack & return after tOwned
   end repeat
   # The engine has the frame in front of these in its own list of stacks
   # (the press made it the active window), and puts the windows in that
   # order at every step of a resize. Going to an open stack while the
   # screen is locked moves it up that list and touches no window, so the
   # frame is last in the list again and the engine leaves the order alone.
   # Only once a resize is under way: at the press itself it would end
   # the resize before it began.
   # And only if the frame is in front of one of them in that list: going
   # to a stack also brings its window to the front a moment later.
   if pRelist is true and tOwned is not empty and \
         lineOffset(kDockFrameStack, tStacks) < lineOffset(line 1 of tOwned, tStacks) then
      lock screen
      __lockMessages
      repeat for each line tStack in tOwned
         go stack tStack
      end repeat
      __unlockMessages
      unlock screen
   end if
   repeat for each line tStack in tOwned
      revDockFrameFloat the windowId of stack tStack
   end repeat
   revIDEDockFrameFloatPanes
end __frameFloatAll

command revIDEDockFrameBelowAgain
   if the mouse is up then revIDEDockFrameBelow
end revIDEDockFrameBelowAgain

/**
On Windows: whether the frame's windows are in the order they belong in,
front to back: the panes, then its other windows, then the frame itself.
*/
private function __frameOrderIsRight
   local tFrameId, tFrameDepth, tStack, tId, tDepth, tPaneMax, tOtherMin
   put the windowId of stack kDockFrameStack into tFrameId
   put revDockFrameDepth(tFrameId) into tFrameDepth
   put -1 into tPaneMax
   put tFrameDepth into tOtherMin
   repeat for each line tStack in the openStacks
      if tStack is kDockFrameStack or the mode of stack tStack is 0 then next repeat
      if not the visible of stack tStack then next repeat
      put the windowId of stack tStack into tId
      if revDockFrameParent(tId) is not tFrameId then next repeat
      put revDockFrameDepth(tId) into tDepth
      if tDepth > tFrameDepth then return false
      if the mode of stack tStack > 3 then
         put max(tPaneMax, tDepth) into tPaneMax
      else
         put min(tOtherMin, tDepth) into tOtherMin
      end if
   end repeat
   return tPaneMax < tOtherMin
end __frameOrderIsRight

/**
On Windows: puts the panes (the palettes of the frame) in front of the
frame's other windows again. Activating one of those can leave them behind
the frame.
*/
command revIDEDockFrameFloatPanes
   if the platform is not "Win32" then exit revIDEDockFrameFloatPanes
   if revIDEDockFrameRect() is empty or sFrameModule is not "loaded" then exit revIDEDockFrameFloatPanes
   if __frameOrderIsRight() then exit revIDEDockFrameFloatPanes
   local tFrameId, tStacks, tIndex, tStack
   put the windowId of stack kDockFrameStack into tFrameId
   put the openStacks into tStacks
   repeat with tIndex = the number of lines of tStacks down to 1
      put line tIndex of tStacks into tStack
      if the mode of stack tStack < 4 or not the visible of stack tStack then next repeat
      if revDockFrameParent(the windowId of stack tStack) is not tFrameId then next repeat
      revDockFrameFloat the windowId of stack tStack
   end repeat
end revIDEDockFrameFloatPanes

private command __frameFloatPanesSoon
   if the platform is not "Win32" or revIDEDockFrameRect() is empty then exit __frameFloatPanesSoon
   if "revIDEDockFrameFloatPanes" is not in the pendingMessages then
      send "revIDEDockFrameFloatPanes" to me in 50 milliseconds
   end if
   # And once more when the system has finished re-ordering the windows:
   # coming back from another application that can take longer.
   if "revIDEDockFrameRefloat" is not in the pendingMessages then
      send "revIDEDockFrameRefloat" to me in 400 milliseconds
   end if
end __frameFloatPanesSoon

command revIDEDockFrameRefloat
   revIDEDockFrameFloatPanes
end revIDEDockFrameRefloat

private function __frameAppActive
   if the platform is not "MacOS" then return true
   return revDockFrameAppActive()
end __frameAppActive

# On macOS the toolbar floats above the stacks while this application is
# in front. Left floating, it would stay in front of the windows of the
# application the user switches to, so it is taken off that level when
# this one goes to the background and put back when it returns.
command revIDEDockFrameToolbarLevel
   if the platform is not "MacOS" then exit revIDEDockFrameToolbarLevel
   if revIDEDockFrameRect() is empty or sFrameModule is not "loaded" then exit revIDEDockFrameToolbarLevel
   if __frameAppActive() then
      revIDEDockFrameAttach
   else
      revDockFrameUnfloat the windowId of stack revIDEPaletteToStackName("menubar")
   end if
end revIDEDockFrameToolbarLevel

private command __frameToolbarLevelSoon
   if the platform is not "MacOS" or revIDEDockFrameRect() is empty then exit __frameToolbarLevelSoon
   revIDEDockFrameToolbarLevel
   # The system reports the change of application a moment after the
   # message, so it is looked at once more.
   if "revIDEDockFrameToolbarLevel" is not in the pendingMessages then
      send "revIDEDockFrameToolbarLevel" to me in 300 milliseconds
   end if
end __frameToolbarLevelSoon

on suspend
   __frameToolbarLevelSoon
   pass suspend
end suspend

on resume
   __frameFloatPanesSoon
   __frameToolbarLevelSoon
   pass resume
end resume

/**
On Windows: dragging a stack can leave the panes behind the frame. They are
put in front again now, and once more when the mouse button is let go.
*/
command revIDEDockFrameAfterStackDrag
   if the platform is not "Win32" or revIDEDockFrameRect() is empty then exit revIDEDockFrameAfterStackDrag
   revIDEDockFrameFloatPanes
   if the mouse is down and "revIDEDockFrameAfterStackDrag" is not in the pendingMessages then
      send "revIDEDockFrameAfterStackDrag" to me in 100 milliseconds
   end if
end revIDEDockFrameAfterStackDrag

on resumeStack
   __frameFloatPanesSoon
   pass resumeStack
end resumeStack

command revIDEDockFrameAttach
   if revIDEDockFrameRect() is empty or sFrameModule is not "loaded" then exit revIDEDockFrameAttach
   local tFrameId, tStack, tNew, tFloat
   __frameToolbarBar
   put the windowId of stack kDockFrameStack into tFrameId
   repeat for each line tStack in the openStacks
      if tStack is kDockFrameStack then next repeat
      if the mode of stack tStack is 0 or not the visible of stack tStack then next repeat
      if not __frameTakes(tStack) then next repeat
      # Not a stack the user is dragging: see __frameStackDragged.
      if tStack is sFrameDragging then next repeat
      # The toolbar floats as the panes do, so that a stack slides under
      # all of them alike and not over the one and under the others.
      # Not while another application is in front, though: a floating
      # window that is no palette would stay in front of that one's.
      if tStack is revIDEPaletteToStackName("menubar") then
         put __frameAppActive() into tFloat
      else
         put the mode of stack tStack is 4 into tFloat
      end if
      get revDockFrameAttach(tFrameId, the windowId of stack tStack, tFloat)
      if it is true then put true into tNew
   end repeat
   if tNew is true then revIDEDockFrameBelow
   __frameZoomBox true
end revIDEDockFrameAttach

# A window attached to the frame is dragged at a quarter of the usual rate
# (some 15 steps a second in place of 60), which looks choppy. So a stack
# that moves with the mouse down is let go for as long as the button is
# held, and attached again when it is released.
#
# Dragging the frame itself moves every attached stack too, with the mouse
# down. The frame reports each step of its own move before they do, so a
# stack that moves just after the frame did is being carried, not dragged.
private command __frameStackDragged pStack
   if sFrameDragging is not empty then exit __frameStackDragged
   # Only where an attached window is moved by the system with the frame.
   if __frameCarries() then exit __frameStackDragged
   if revIDEDockFrameRect() is empty or sFrameModule is not "loaded" then exit __frameStackDragged
   if the mouse is up then exit __frameStackDragged
   if sFrameMovedAt is not empty and the milliseconds - sFrameMovedAt < 600 then exit __frameStackDragged
   if pStack is empty or there is not a stack pStack then exit __frameStackDragged
   if the mode of stack pStack is not 1 or revIDEStackNameIsIDEStack(pStack) then exit __frameStackDragged
   if revDockFrameParent(the windowId of stack pStack) is 0 then exit __frameStackDragged
   # Not in full screen: a stack let go of there drops out of sight behind
   # the frame. It stays attached, and so drags at the slower rate.
   if revDockFrameIsFullScreen(the windowId of stack kDockFrameStack) then exit __frameStackDragged
   put pStack into sFrameDragging
   revDockFrameDetach the windowId of stack pStack
   send "revIDEDockFrameDragEnded" to me in 150 milliseconds
end __frameStackDragged

command revIDEDockFrameDragEnded
   if the mouse is down then
      send "revIDEDockFrameDragEnded" to me in 150 milliseconds
      exit revIDEDockFrameDragEnded
   end if
   local tStack
   put sFrameDragging into tStack
   put empty into sFrameDragging
   revIDEDockFrameAttach
   revIDEDockFrameKeepInWell tStack
end revIDEDockFrameDragEnded

/**
The toolbar floats above the user's stacks, so a stack whose title bar is
under it could not be moved or closed any more. Such a stack is brought
down to just below the toolbar; one that is bigger than the space between
the panes (a stack that was maximised, say) is made to fill that space.
*/
command revIDEDockFrameKeepInWell pStack
   # For the Docked Layout on every platform, with the frame window or
   # without it: the toolbar floats above the user's stacks either way.
   if not revIDEDockIsOn() then exit revIDEDockFrameKeepInWell
   if the mouse is down then
      # Still being moved or sized: looked at again once it is let go of.
      __keepInWellIn pStack, 200
      exit revIDEDockFrameKeepInWell
   end if
   if pStack is empty or there is not a stack pStack then exit revIDEDockFrameKeepInWell
   if the mode of stack pStack is not 1 or not the visible of stack pStack then exit revIDEDockFrameKeepInWell
   if revIDEStackNameIsIDEStack(pStack) then exit revIDEDockFrameKeepInWell
   
   local tWell, tOuter, tTitle, tFrame
   put revIDEDockWellRect() into tWell
   put revIDEDockFrameRect() into tFrame
   if tFrame is empty then
      # No frame window: the toolbar spans what the layout covers.
      local tMenuBar
      put revIDEPaletteToStackName("menubar") into tMenuBar
      if there is not a stack tMenuBar or the mode of stack tMenuBar is 0 then exit revIDEDockFrameKeepInWell
      put the rect of stack tMenuBar into tFrame
   end if
   put the effective rect of stack pStack into tOuter
   if the number of items of tWell is not 4 then exit revIDEDockFrameKeepInWell
   put the top of stack pStack - item 2 of tOuter into tTitle
   local tFill
   put item 1 of tWell, item 2 of tWell + tTitle, item 3 of tWell, item 4 of tWell into tFill
   if item 2 of tOuter >= item 2 of tWell then
      # Clear of the toolbar: this is where its green button takes it back
      # to, once it has been made to fill the space.
      if the rect of stack pStack is not tFill then
         put the rect of stack pStack into sFrameRestoreRect[pStack]
         put false into sFrameFilled[pStack]
      end if
      exit revIDEDockFrameKeepInWell
   end if
   # Only a stack that is over the frame: one on another screen is left.
   if item 3 of tOuter <= item 1 of tFrame or item 1 of tOuter >= item 3 of tFrame then exit revIDEDockFrameKeepInWell
   if item 3 of tOuter - item 1 of tOuter > item 3 of tWell - item 1 of tWell \
         or item 4 of tOuter - item 2 of tOuter > item 4 of tWell - item 2 of tWell then
      # Maximised. The system knows nothing of the space between the panes,
      # so the green button always asks for the whole screen: the first
      # time the stack is made to fill the space, the next time it goes
      # back to where it was.
      if sFrameFilled[pStack] is true and sFrameRestoreRect[pStack] is not empty then
         put false into sFrameFilled[pStack]
         set the rect of stack pStack to sFrameRestoreRect[pStack]
      else
         put true into sFrameFilled[pStack]
         set the rect of stack pStack to tFill
      end if
   else
      set the top of stack pStack to item 2 of tWell + tTitle
   end if
end revIDEDockFrameKeepInWell

private command __keepInWellIn pStack, pMilliseconds
   local tMessage
   repeat for each line tMessage in the pendingMessages
      if item 3 of tMessage is "revIDEDockFrameKeepInWell" then cancel item 1 of tMessage
   end repeat
   send "revIDEDockFrameKeepInWell pStack" to me in pMilliseconds milliseconds
end __keepInWellIn

private command __frameKeepInWellSoon pTarget
   if not revIDEDockIsOn() then exit __frameKeepInWellSoon
   local tStack, tMessage
   if word 1 of pTarget is "card" then
      put the short name of the owner of pTarget into tStack
   else if word 1 of pTarget is "stack" then
      put the short name of pTarget into tStack
   else
      exit __frameKeepInWellSoon
   end if
   if the mode of stack tStack is not 1 or revIDEStackNameIsIDEStack(tStack) then exit __frameKeepInWellSoon
   # Once the move or the zoom is over, not at each step of it.
   __keepInWellIn tStack, 400
end __frameKeepInWellSoon

on resizeStack
   if revIDEDockFrameTookZoom() then pass resizeStack
   if revIDEDockIsOn() then __frameKeepInWellSoon the long id of the target
   pass resizeStack
end resizeStack

on moveStack
   if revIDEDockFrameRect() is not empty and the mouse is down then
      local tTarget
      put the long id of the target into tTarget
      # Not for the panes as the layout moves them, nor the frame itself:
      # only a window the user is dragging.
      if sLayingOut is not true and kDockFrameStack is not in tTarget then
         revIDEDockFrameAfterStackDrag
      end if
      if word 1 of tTarget is "card" then
         __frameStackDragged the short name of the owner of tTarget
      else if word 1 of tTarget is "stack" then
         __frameStackDragged the short name of tTarget
      end if
   else if revIDEDockIsOn() then
      __frameKeepInWellSoon the long id of the target
   end if
   pass moveStack
end moveStack

# The toolbar runs the width of the frame. It lays itself out only when
# asked, so it is asked whenever the frame's width is no longer its own.
# It cannot be narrower than its buttons; the frame is then kept that wide.
private command __frameMenubarFit
   local tMenuBar, tFrame, tWidth
   put revIDEPaletteToStackName("menubar") into tMenuBar
   put revIDEDockFrameRect() into tFrame
   if tFrame is empty or there is not a stack tMenuBar or the mode of stack tMenuBar is 0 then exit __frameMenubarFit
   put item 3 of tFrame - item 1 of tFrame into tWidth
   if the width of stack tMenuBar is not tWidth then
      # On Windows, during a resize, the toolbar's window takes its new
      # width first. Its layout then changes only what is in it, with the
      # screen locked, and it is drawn once; otherwise it is drawn laid out
      # for the new width in a window of the old one, and again when the
      # window follows, which flickers at every step.
      if the platform is "Win32" and the mouse is down and tWidth >= the minWidth of stack tMenuBar then
         # In one step, to where it belongs: when the frame's left edge is
         # the one being dragged the toolbar has to follow it, and sizing
         # it first and moving it afterwards shows it in between.
         local tArea
         put revIDEStackScreenRect(tMenuBar, true) into tArea
         __lockMessages
         if tArea is "0,0,0,0" then
            set the width of stack tMenuBar to tWidth
         else
            set the rect of stack tMenuBar to item 1 of tArea, item 2 of tArea, \
                  item 1 of tArea + tWidth, item 2 of tArea + the height of stack tMenuBar
         end if
         __unlockMessages
         dispatch "layoutMenu" to stack tMenuBar
      else
         __relayoutMenubar
      end if
      if the width of stack tMenuBar > tWidth then
         put the width of stack tMenuBar into tWidth
         set the minWidth of stack kDockFrameStack to tWidth
         if the mouse is up then
            __lockMessages
            set the rect of stack kDockFrameStack to item 1 of tFrame, item 2 of tFrame, item 1 of tFrame + tWidth, item 4 of tFrame
            __unlockMessages
         end if
      end if
   end if
   __frameMenubarHome
end __frameMenubarFit

/**
Sent by the frame window as it is resized. The engine locks the screen
around that message, and a stack's rect that is set while the screen is
locked is applied later, by opening its window again. On Windows that brings
the window to the front: the toolbar then came in front of the panes, with
the stacks and the frame behind it, at every step of a resize. So there the
screen is unlocked while the windows are laid out. (Doing it just after the
message instead is no good: nothing that is sent arrives until the resize
is over.)
*/
# On Linux, with the frame at rest: how many of the screen's pixels make
# one of the engine's, from where the window says it is and where the
# engine has it. Empty (and the window is then not asked during a drag) if
# the two do not agree at that scale.
private command __frameRealScale
   put empty into sFrameRealScale
   if the platform is not "Linux" or sFrameModule is not "loaded" then exit __frameRealScale
   if there is not a stack kDockFrameStack or the mode of stack kDockFrameStack is 0 then exit __frameRealScale
   local tReal, tRect, tScale, tIndex
   put revDockFrameRealRect(the windowId of stack kDockFrameStack) into tReal
   put the rect of stack kDockFrameStack into tRect
   if the number of items of tReal is not 4 or item 3 of tRect <= item 1 of tRect then exit __frameRealScale
   put (item 3 of tReal - item 1 of tReal) / (item 3 of tRect - item 1 of tRect) into tScale
   if tScale < 0.5 or tScale > 4 then exit __frameRealScale
   repeat with tIndex = 1 to 4
      if abs(item tIndex of tReal / tScale - item tIndex of tRect) > 2 then exit __frameRealScale
   end repeat
   put tScale into sFrameRealScale
end __frameRealScale

command revIDEDockFrameResized
   local tLocked
   if the platform is "Win32" and the lockScreen then
      put true into tLocked
      unlock screen
   end if
   put false into sFrameMovePending
   # While the left or top edge is dragged the engine has the frame's new
   # position at once but its new size only some steps later, so the rect
   # it gives has the right or bottom edge out of place by as much as the
   # drag has gone on since. That edge is not moving at all: it is taken
   # from where the frame was before the drag. (Not when the frame is as
   # small as it can be, where the edge pushes the whole frame along.)
   if the platform is not "MacOS" and the mouse is down then put true into sFrameEdgeDrag
   if the platform is "Linux" and the mouse is down and sFrameModule is "loaded" then
      # On Linux the window is asked where it is: the engine also has the
      # new size before the new place at some steps.
      # It answers in the screen's own pixels, which on a scaled display
      # are not the engine's: see __frameRealScale.
      local tReal, tItem, tRound
      put revDockFrameRealRect(the windowId of stack kDockFrameStack) into tReal
      if the number of items of tReal is 4 and sFrameRealScale is a number then
         repeat for each item tItem in tReal
            put round(tItem / sFrameRealScale) & comma after tRound
         end repeat
         delete the last char of tRound
         if tRound is not the rect of stack kDockFrameStack then put tRound into sFrameLiveRect
      end if
   else if the platform is "Win32" and the mouse is down and sFrameRestRect is not empty then
      local tRect, tLive
      put the rect of stack kDockFrameStack into tRect
      put tRect into tLive
      if item 1 of tRect is not item 1 of sFrameRestRect \
            and the width of stack kDockFrameStack > the minWidth of stack kDockFrameStack then
         put item 3 of sFrameRestRect into item 3 of tLive
      end if
      if item 2 of tRect is not item 2 of sFrameRestRect \
            and the height of stack kDockFrameStack > the minHeight of stack kDockFrameStack then
         put item 4 of sFrameRestRect into item 4 of tLive
      end if
      if tLive is not tRect then put tLive into sFrameLiveRect
   end if
   revIDEDockFrameChanged
   put empty into sFrameLiveRect
   if tLocked is true then lock screen
end revIDEDockFrameResized

/**
Sent by the frame window when it is moved or resized. Its windows move with
it by themselves; when its size changes they are laid out again.
*/
command revIDEDockFrameChanged
   if not revIDEDockIsOn() or sLayingOut is true then exit revIDEDockFrameChanged
   # From the first step of an edge drag on Windows until the frame has
   # settled, nothing is carried: the rects the engine gives in between
   # (and for a moment after the button is let go) can look like a move of
   # the whole frame when only an edge has moved.
   if the mouse is up then __frameRealScale
   if sFrameEdgeDrag is true then
      put revIDEDockFrameRect() into sFrameCarriedRect
   else
      if the mouse is up then put the rect of stack kDockFrameStack into sFrameRestRect
      __frameCarry
   end if
   __frameMenubarFit
   revIDEDockLayout
   # On Windows a press on the frame's edge puts it in front of its own
   # windows, and they are not raised again until the button is let go
   # (that would end the resize): until then they are only put in front.
   if the mouse is down then __frameFloatAll true
   if "revIDEDockFrameSettled" is not in the pendingMessages then
      send "revIDEDockFrameSettled" to me in 400 milliseconds
   end if
end revIDEDockFrameChanged

/**
Sent by the frame window as it is moved. Its windows are carried with it by
the system, so nothing is laid out until it has been dropped.
*/
# Where the frame's own title bar is seen (Linux, background showing):
# whether the pointer is on it, so that a move of the frame with the mouse
# down is the frame being dragged by it and not by an edge.
private function __frameTitleDrag
   if __frameToolbarHasBar() or not __frameCarries() then return false
   # Looked at once, at the first step of a drag: the pointer is not
   # reported as it moves while the window manager has hold of the window.
   if sFrameDragKind is not empty then return sFrameDragKind is "title"
   put "edge" into sFrameDragKind
   local tRect, tLoc, tBar
   put the rect of stack kDockFrameStack into tRect
   put the screenMouseLoc into tLoc
   put __frameTitleBar() into tBar
   if item 2 of tLoc >= item 2 of tRect or item 2 of tLoc < item 2 of tRect - tBar + 6 then return false
   if item 1 of tLoc > item 1 of tRect + 12 and item 1 of tLoc < item 3 of tRect - 12 then put "title" into sFrameDragKind
   return sFrameDragKind is "title"
end __frameTitleDrag

command revIDEDockFrameMoved
   if not revIDEDockIsOn() or sLayingOut is true then exit revIDEDockFrameMoved
   # On Windows and Linux the frame is moved by its toolbar (see
   # revIDEDockFrameToolbarMoved), so when it moves with the mouse down its
   # left or top edge is being dragged. The move is reported before the
   # new size: carrying the windows now would shift them all by the
   # distance the edge moved, and the layout that follows the resize would
   # put the panes back, at every step. The resize lays everything out.
   # Unless no resize follows: then the edge is being pushed past the
   # frame's smallest width or height, which slides the whole frame along.
   # That shows at the next move, when the one before is still waiting for
   # its resize and the frame is as small as it can be; the windows are
   # then carried as for any move.
   if the platform is not "MacOS" and the mouse is down and not __frameTitleDrag() then
      put the milliseconds into sFrameMovedAt
      if sFrameMovePending is true and (the width of stack kDockFrameStack <= the minWidth of stack kDockFrameStack \
            or the height of stack kDockFrameStack <= the minHeight of stack kDockFrameStack) then
         __frameCarry
      else
         put true into sFrameMovePending
      end if
      if "revIDEDockFrameSettled" is not in the pendingMessages then
         send "revIDEDockFrameSettled" to me in 400 milliseconds
      end if
      exit revIDEDockFrameMoved
   end if
   # Not for a move that arrives late from an edge drag just ended.
   if sFrameEdgeDrag is not true then __frameCarry
   if the mouse is down then put the milliseconds into sFrameMovedAt
   if the mouse is up then
      revIDEDockFrameChanged
      exit revIDEDockFrameMoved
   end if
   if "revIDEDockFrameSettled" is not in the pendingMessages then
      send "revIDEDockFrameSettled" to me in 400 milliseconds
   end if
end revIDEDockFrameMoved

/**
Sent by the toolbar when it has moved while the frame is on. With the mouse
down it is being carried by the frame (or pulled about by the user), so it
is left alone until the mouse is up; then it goes back to its place.
*/
/**
Sent to the frame window when the appearance or the IDE theme changes.
*/
command revIDEDockFrameRecolor
   if there is not a stack kDockFrameStack then exit revIDEDockFrameRecolor
   if the backgroundColor of stack kDockFrameStack is not __frameColor() then
      set the backgroundColor of stack kDockFrameStack to __frameColor()
   end if
end revIDEDockFrameRecolor

/**
On Windows the toolbar's title bar lies over the frame's, so its maximise
button stands in for the frame's. When it has been pressed the toolbar is
put back as it was and the frame is maximised, or restored, instead.
Returns true if that happened.
*/
function revIDEDockFrameTookZoom
   if the platform is not "Win32" then return false
   if revIDEDockFrameRect() is empty or sFrameModule is not "loaded" then return false
   local tMenuBar
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is not a stack tMenuBar or the mode of stack tMenuBar is 0 then return false
   if not revDockFrameTakeZoom(the windowId of stack tMenuBar) then return false
   if "revIDEDockFrameToggleMaximise" is not in the pendingMessages then
      send "revIDEDockFrameToggleMaximise" to me in 50 milliseconds
   end if
   return true
end revIDEDockFrameTookZoom

/**
Makes the frame fill its screen, or puts it back to the size it had.
*/
command revIDEDockFrameToggleMaximise
   if revIDEDockFrameRect() is empty then exit revIDEDockFrameToggleMaximise
   local tRect, tScreen, tLine, tLoc, tMax, tNew
   put revIDEDockFrameRect() into tRect
   put (item 1 of tRect + item 3 of tRect) div 2, (item 2 of tRect + item 4 of tRect) div 2 into tLoc
   repeat for each line tLine in the working screenRects
      if tLoc is within tLine then put tLine into tScreen
   end repeat
   if tScreen is empty then put line 1 of the working screenRects into tScreen
   put tScreen into tMax
   add __frameTitleBar() to item 2 of tMax
   if abs(item 1 of tRect - item 1 of tMax) < 3 and abs(item 2 of tRect - item 2 of tMax) < 3 \
         and abs(item 3 of tRect - item 3 of tMax) < 3 and abs(item 4 of tRect - item 4 of tMax) < 3 then
      put sFrameUnmaximisedRect into tNew
      if the number of items of tNew is not 4 then
         put tMax into tNew
         add (item 3 of tMax - item 1 of tMax) div 10 to item 1 of tNew
         add (item 4 of tMax - item 2 of tMax) div 10 to item 2 of tNew
         subtract (item 3 of tMax - item 1 of tMax) div 10 from item 3 of tNew
         subtract (item 4 of tMax - item 2 of tMax) div 10 from item 4 of tNew
      end if
   else
      put tRect into sFrameUnmaximisedRect
      put tMax into tNew
   end if
   put empty into sFrameCarriedRect
   set the rect of stack kDockFrameStack to tNew
   revIDEDockFrameChanged
   if "revIDEDockFrameSettled" is not in the pendingMessages then
      send "revIDEDockFrameSettled" to me in 400 milliseconds
   end if
end revIDEDockFrameToggleMaximise

# On Windows: the toolbar's maximise button can be pressed while the frame
# is there. See revIDEDockFrameTookZoom.
private command __frameZoomBox pOn
   if the platform is not "Win32" or sFrameModule is not "loaded" then exit __frameZoomBox
   local tMenuBar
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is not a stack tMenuBar or the mode of stack tMenuBar is 0 then exit __frameZoomBox
   # Not again at each step of a drag: this is called at every layout, and
   # setting it redraws the toolbar's border.
   if the mouse is down and sFrameZoomBoxSet is (the windowId of stack tMenuBar, pOn) then exit __frameZoomBox
   put (the windowId of stack tMenuBar, pOn) into sFrameZoomBoxSet
   revDockFrameZoomBox the windowId of stack tMenuBar, pOn
end __frameZoomBox

command revIDEDockFrameToolbarMoved
   if revIDEDockFrameTookZoom() then exit revIDEDockFrameToolbarMoved
   if sLayingOut is true then exit revIDEDockFrameToolbarMoved
   if __frameToolbarHasBar() and revIDEDockFrameRect() is not empty then
      # Here the toolbar has a title bar of its own, which lies over the
      # frame's: it is the one the user takes hold of. So the frame goes
      # where the toolbar is taken, and the other windows with it.
      local tMenuBar, tHome, tDX, tDY, tWas
      put revIDEPaletteToStackName("menubar") into tMenuBar
      put revIDEDockFrameLayoutRect() into tHome
      put the left of stack tMenuBar - item 1 of tHome into tDX
      put the top of stack tMenuBar - item 2 of tHome into tDY
      if tDX is not 0 or tDY is not 0 then
         if sFrameCarriedRect is empty then put revIDEDockFrameRect() into sFrameCarriedRect
         put sLayingOut into tWas
         put true into sLayingOut
         set the topLeft of stack kDockFrameStack to the left of stack kDockFrameStack + tDX, \
               the top of stack kDockFrameStack + tDY
         put tWas into sLayingOut
         __frameCarry tMenuBar
         put the rect of stack kDockFrameStack into sFrameRestRect
      end if
      # On Windows each step of the drag puts the toolbar, the stacks and
      # the frame in front of the panes: they are put back at once, and not
      # only when the drag is next looked at.
      if the mouse is down then __frameFloatAll
      if "revIDEDockFrameSettled" is not in the pendingMessages then
         send "revIDEDockFrameSettled" to me in 400 milliseconds
      end if
      exit revIDEDockFrameToolbarMoved
   end if
   if the mouse is down then
      if "revIDEDockFrameSettled" is not in the pendingMessages then
         send "revIDEDockFrameSettled" to me in 400 milliseconds
      end if
      exit revIDEDockFrameToolbarMoved
   end if
   __frameMenubarHome
end revIDEDockFrameToolbarMoved

command revIDEDockFrameSettled
   if the mouse is down then
      if "revIDEDockFrameSettled" is not in the pendingMessages then
         send "revIDEDockFrameSettled" to me in 400 milliseconds
      end if
      exit revIDEDockFrameSettled
   end if
   if revIDEDockFrameRect() is empty then exit revIDEDockFrameSettled
   # A last move of the frame that no resize followed: see
   # revIDEDockFrameMoved.
   if sFrameMovePending is true then
      put false into sFrameMovePending
      if the width of stack kDockFrameStack <= the minWidth of stack kDockFrameStack \
            or the height of stack kDockFrameStack <= the minHeight of stack kDockFrameStack then
         __frameCarry
      end if
   end if
   # After a drag the engine can be a pixel or two behind where the window
   # was dropped. Setting its rect puts the window where the engine has it,
   # so that the toolbar and panes, placed by that rect, sit exactly in it.
   local tRect
   put revIDEDockFrameRect() into tRect
   if the platform is "MacOS" then
      put true into sLayingOut
      set the rect of stack kDockFrameStack to item 1 of tRect + 1, item 2 to 4 of tRect
      set the rect of stack kDockFrameStack to tRect
      put false into sLayingOut
   end if
   put revIDEDockFrameRect() into sFrameRestRect
   put empty into sFrameDragKind
   put false into sFrameEdgeDrag
   put revIDEDockFrameRect() into sFrameCarriedRect
   __frameMenubarFit
   revIDESetPreference kDockFrameRectPreference, revIDEDockFrameRect()
   revIDEDockLayout
   # On Windows moving the frame activates it, which puts it in front of
   # its own windows: they are raised again.
   revIDEDockFrameBelow
   # Coming out of full screen the system puts the panes back on the
   # ordinary window level a moment after the frame has its size, so they
   # are gone over once more when that is over.
   if "revIDEDockFrameAttach" is not in the pendingMessages then
      send "revIDEDockFrameAttach" to me in 1500 milliseconds
   end if
end revIDEDockFrameSettled

# A stack that opens, or comes back from being minimised, is not attached
# to the frame (the engine lets a minimised window go).
private command __frameAttachSoon
   if revIDEDockFrameRect() is empty then exit __frameAttachSoon
   if "revIDEDockFrameAttach" is not in the pendingMessages then
      send "revIDEDockFrameAttach" to me in 150 milliseconds
   end if
end __frameAttachSoon

on uniconifyStack
   __frameAttachSoon
   pass uniconifyStack
end uniconifyStack

on openStack
   __frameAttachSoon
   pass openStack
end openStack

################################################################################
# Detaching a pane
################################################################################

# A pane can be detached from the layout: it gets its title bar back and
# floats like an ordinary palette, where the user puts it, while the rest
# stay docked. Which panes are detached is remembered in a preference, as a
# list of "project browser", "inspector" and "message box".

# The kind of pane a stack is, or empty if it is not one the layout places.
private function __paneKey pStackName
   if pStackName begins with kInspectorPrefix then return "inspector"
   if pStackName is revIDEPaletteToStackName("project browser") then return "project browser"
   if pStackName is revIDEPaletteToStackName("message box") then return "message box"
   if pStackName begins with revIDEScriptEditorPrefix() and pStackName is __scriptEditorStack() then
      return "script editor"
   end if
   return empty
end __paneKey

/**
Returns true if the named stack is a pane the user can detach or dock:
the docked layout is on and the stack is one of its panes.
*/
function revIDEDockCanDetach pStackName
   # A further, locked inspector is always floating: see
   # __floatOtherInspectors.
   if __isFloatedInspector(pStackName) then return false
   return revIDEDockIsOn() and __paneKey(pStackName) is not empty
end revIDEDockCanDetach

/**
Returns true if the named stack is a pane the user has detached.
*/
function revIDEDockIsDetached pStackName
   local tKey
   put __paneKey(pStackName) into tKey
   if tKey is empty then return false
   if __isFloatedInspector(pStackName) then return true
   return tKey is among the items of revIDEGetPreference(kDockDetachedPreference)
end revIDEDockIsDetached

/**
Detaches a docked pane, or docks a detached one. Sent by the button in the
pane's header.
*/
command revIDEDockToggleDetached pStackName
   if not revIDEDockCanDetach(pStackName) then exit revIDEDockToggleDetached
   revIDEDockSetDetached pStackName, not revIDEDockIsDetached(pStackName)
end revIDEDockToggleDetached

/**
Detaches a pane from the layout or puts it back.

pStackName: the pane's stack (any inspector stands for the inspector).
pDetached (boolean): true to float it, false to dock it.
*/
command revIDEDockSetDetached pStackName, pDetached
   local tKey, tList, tNew, tItem
   put __paneKey(pStackName) into tKey
   if tKey is empty then exit revIDEDockSetDetached
   if (pDetached is true) is revIDEDockIsDetached(pStackName) then exit revIDEDockSetDetached
   
   put revIDEGetPreference(kDockDetachedPreference) into tList
   repeat for each item tItem in tList
      if tItem is tKey or tItem is empty then next repeat
      if tNew is empty then
         put tItem into tNew
      else
         put comma & tItem after tNew
      end if
   end repeat
   
   local tOpen, tOldRect
   put (there is a stack pStackName and the mode of stack pStackName is not 0) into tOpen
   
   if pDetached is true then
      if tNew is empty then
         put tKey into tNew
      else
         put comma & tKey after tNew
      end if
      if tOpen then put the rect of stack pStackName into tOldRect
      revIDESetPreference kDockDetachedPreference, tNew
      if tOpen then
         __restoreDecorations pStackName
         __restorePaneMode pStackName
         set the rect of stack pStackName to __floatingRect(tKey, tOldRect)
      end if
   else
      revIDESetPreference kDockDetachedPreference, tNew
   end if
   
   if tOpen then
      # The button in the header says what it will do next.
      dispatch "generateFrame" to stack pStackName
   end if
   __relayoutMenubar
   revIDEDockEnsurePanes
end revIDEDockSetDetached

# Where a pane goes when it is detached: just clear of where it was, so that
# it is plainly the same window come loose.
private function __floatingRect pKey, pOldRect
   local tLeft, tTop, tWidth, tHeight, tScreen
   put item 3 of pOldRect - item 1 of pOldRect into tWidth
   put item 4 of pOldRect - item 2 of pOldRect into tHeight
   put revIDEStackScreenRect(revIDEPaletteToStackName("menubar"), true) into tScreen
   if pKey is "message box" then
      put min(tWidth, 700) into tWidth
      put item 1 of pOldRect + 60 into tLeft
      put item 2 of pOldRect - 60 into tTop
   else
      put min(tHeight, 520) into tHeight
      put item 1 of pOldRect - tWidth - 40 into tLeft
      put item 2 of pOldRect + 60 into tTop
   end if
   put max(tLeft, item 1 of tScreen + 20) into tLeft
   put max(tTop, item 2 of tScreen + 60) into tTop
   return tLeft, tTop, tLeft + tWidth, tTop + tHeight
end __floatingRect

/**
Sent by the IDE when the user closes a palette (Tools menu or its key). A
docked Project Browser closed this way stays closed until the user opens it
again, and the inspector takes the whole column meanwhile.
*/
command revIDEDockPaneClosedByUser pStackName
   if not revIDEDockIsOn() then exit revIDEDockPaneClosedByUser
   if pStackName is not revIDEPaletteToStackName("project browser") then exit revIDEDockPaneClosedByUser
   if revIDEDockIsDetached(pStackName) then exit revIDEDockPaneClosedByUser
   put true into sBrowserClosedByUser
   put false into sBrowserOpenedByUser
end revIDEDockPaneClosedByUser

/**
Called just before a pane is opened or shown. Lays the panes out as if it
were on screen already, so that it first appears in its place, without a
title bar, instead of at its floating position and then jumping.
*/
command revIDEDockPlaceBeforeShowing pStackName
   if not revIDEDockIsOn() then exit revIDEDockPlaceBeforeShowing
   if pStackName is revIDEPaletteToStackName("project browser") then
      put false into sBrowserClosedByUser
      # Opened with no stack to go with, and not by this library: the user
      # asked for it, and it stays until they close it.
      if sStagingPanes is not true and not __hasUserStack() \
            and pStackName is not among the lines of sHiddenForRun then
         put true into sBrowserOpenedByUser
      end if
   end if
   if not revIDEDockManages(pStackName) then exit revIDEDockPlaceBeforeShowing
   if there is not a stack pStackName then exit revIDEDockPlaceBeforeShowing
   if sLayingOut is true then exit revIDEDockPlaceBeforeShowing
   
   # A pane hidden for Run mode stays hidden: the inspector is refreshed
   # each time a stack of the user's comes to the front, but reopening a
   # hidden palette does not show it. Laid out as if it were about to
   # appear, the column's divider was opened and closed again each time;
   # on Windows a window takes the activation as it opens, so the stack
   # lost it and got it back, which refreshed the inspector again, and the
   # stack's title bar flashed for as long as it was in Run mode.
   if pStackName is among the lines of sHiddenForRun \
         and the mode of stack pStackName is not 0 \
         and not the visible of stack pStackName then
      exit revIDEDockPlaceBeforeShowing
   end if
   
   local tError
   put pStackName into sAboutToShow
   try
      revIDEDockLayout
   catch tError
   end try
   put empty into sAboutToShow
end revIDEDockPlaceBeforeShowing

/**
Sets the windowBoundingRect to the space left between the panes.
Called by ideSetWindowBoundingRect while the docked layout is on.
*/
command revIDEDockSetBoundingRect
   if sWellRect is empty then
      revIDEDockLayout
   end if
   if sWellRect is not empty then
      set the windowBoundingRect to sWellRect
   end if
end revIDEDockSetBoundingRect

################################################################################
# Which panes are open
################################################################################

/**
Shows or hides the Project Browser and the property inspector to suit the
moment. They are on screen together when there is a stack to work on, the
tool is not the browse tool (Run mode) and the user has not hidden them with
the toolbar's Inspectors button; otherwise both are out of the way and the stack
has the whole screen.

With no stack of the user's open they are not brought up, but what the user
opens stays: the Project Browser until it is closed, and the inspector for
as long as what it was asked to show exists (a stack of the IDE, say).
*/
command revIDEDockEnsurePanes
   if not revIDEDockIsOn() then exit revIDEDockEnsurePanes
   # Here as well as where the layout is switched on: at start-up the
   # property is set back to its default after the first layout is done.
   __hidePanesInBackground true
   if revIDEDockScriptEditorIsOn() then
      __ensureScriptPanes
   end if
   
   local tStack
   if __panesWanted() then
      __showPanesHiddenForRun
      __closeInspectorsWithoutTarget
      
      # An inspector that is open but hidden would otherwise be reused
      # as it is, and stay hidden.
      repeat for each line tStack in the openStacks
         if tStack begins with kInspectorPrefix and the mode of stack tStack is not 0 \
               and not the visible of stack tStack then
            show stack tStack
         end if
      end repeat
      
      # Each pane takes a fraction of a second to open, so opened in
      # place they arrive one after the other. To have them arrive as one,
      # they are opened off screen (the layout shifts them while
      # sStagingPanes is set) and then moved into place together, which
      # is instant.
      local tObjects, tNeedInspector, tNeedBrowser, tError
      put empty into tObjects
      put false into tNeedInspector
      if __inspectorStack() is empty and not revIDEDockIsDetached(kInspectorPrefix) then
         put __inspectTarget() into tObjects
         put tObjects is not empty into tNeedInspector
      end if
      put not __isShowing(revIDEPaletteToStackName("project browser")) into tNeedBrowser
      # A detached pane is the user's to open and close.
      if revIDEDockIsDetached(revIDEPaletteToStackName("project browser")) then
         put false into tNeedBrowser
      end if
      # So is one the user has closed.
      if sBrowserClosedByUser is true then
         put false into tNeedBrowser
      end if
      
      if tNeedInspector or tNeedBrowser then
         put true into sStagingPanes
         try
            if tNeedInspector then
               revIDEInspectObjects tObjects
            end if
            if tNeedBrowser then
               revIDEOpenPalette "project browser"
            end if
         catch tError
         end try
         put false into sStagingPanes
      end if
   else
      # Run mode and the Inspectors button hide every pane. With only the
      # user's stacks missing, the panes the user opened stay.
      local tKeepOpened, tLine
      put __panesAllowed() into tKeepOpened
      repeat for each line tStack in __dockedStacks()
         if tStack is revIDEPaletteToStackName("message box") then next repeat
         if revIDEDockIsDetached(tStack) then next repeat
         if tKeepOpened and __openedByUser(tStack) then
            # Back from Run mode, or from being switched off.
            put lineOffset(return & tStack & return, return & sHiddenForRun) into tLine
            if tLine > 0 then
               delete line tLine of sHiddenForRun
               if the mode of stack tStack is not 0 and not the visible of stack tStack then
                  show stack tStack
               end if
            end if
            next repeat
         end if
         if __isShowing(tStack) then
            hide stack tStack
            put tStack & return after sHiddenForRun
         end if
      end repeat
   end if
   
   revIDEDockLayout
   revIDEDockToolbarRefresh
end revIDEDockEnsurePanes

# Whether the Project Browser and the inspector should be on screen.
private function __panesWanted
   return __panesAllowed() and __hasUserStack()
end __panesWanted

# True for a docked pane the user opened with no stack of their own open:
# the Project Browser, or an inspector that still has what it was asked to
# show.
private function __openedByUser pStack
   if pStack is revIDEPaletteToStackName("project browser") then
      return sBrowserOpenedByUser is true
   end if
   if pStack begins with kInspectorPrefix then
      if there is not a stack pStack then return false
      if the mode of stack pStack is 0 then return false
      return __inspectorHasTarget(pStack)
   end if
   return false
end __openedByUser

# True if at least one of the objects an inspector is showing exists.
private function __inspectorHasTarget pStack
   local tObject
   try
      repeat for each line tObject in the cSelectedObjects of stack pStack
         if exists(tObject) then return true
      end repeat
   catch tObject
   end try
   return false
end __inspectorHasTarget

# False while the panes are switched off whatever is open: in Run mode, by
# the Inspectors button, or for a detached Script Editor.
private function __panesAllowed
   if the tool is "browse tool" then return false
   if revIDEGetPreference(kDockPanesPreference) is true then return false
   # Not while a detached Script Editor is the window in front, if the
   # Script Editor preference to hide the palettes is on: the IDE hides
   # them for it, and they must not be brought straight back. (A docked
   # Script Editor is a pane like the others and hides nothing.)
   if revIDEGetPreference("cSEHidePalettes") is true and __floatingEditorHasFocus() then return false
   return true
end __panesAllowed

# True if the keyboard is in a Script Editor. (The Script Editor is not "the
# top stack" even when it is in front, so that cannot be used to tell.)
private function __scriptEditorHasFocus
   local tObject
   put the focusedObject into tObject
   if tObject is empty then return false
   return revTargetStack(tObject) begins with revIDEScriptEditorPrefix()
end __scriptEditorHasFocus

# True if the keyboard is in a Script Editor other than the docked one.
private function __floatingEditorHasFocus
   if not __scriptEditorHasFocus() then return false
   return revTargetStack(the focusedObject) is not __dockedEditor()
end __floatingEditorHasFocus

# True if a stack of the user's is open in a window of its own.
private function __hasUserStack
   return __firstUserStack() is not empty
end __hasUserStack

# The name of the first of the user's stacks that is open and visible, in
# front-to-back order, or empty. Any kind of window counts, not only an
# editable one: a stack whose style has been set to modeless or palette in
# the inspector is still the stack being worked on, and the panes have to
# stay so that it can be set back.
private function __firstUserStack
   local tStack
   repeat for each line tStack in the openStacks
      if revIDEStackIsPartOfIDE(tStack) then next repeat
      if the mode of stack tStack is 0 then next repeat
      if not the visible of stack tStack then next repeat
      return tStack
   end repeat
   return empty
end __firstUserStack

/**
Sent by the toolbar's Inspectors button: hides the Project Browser and the
inspector, or brings them back. The choice is remembered.
*/
command revIDEDockTogglePanes
   revIDESetPreference kDockPanesPreference, (revIDEGetPreference(kDockPanesPreference) is not true)
   revIDEDockEnsurePanes
end revIDEDockTogglePanes

/**
Returns what the docked inspector should show when nothing is selected: the
stack being worked on. Empty if the user has no stack open.
*/
function revIDEDockInspectTarget
   return __inspectTarget()
end revIDEDockInspectTarget

# What the inspector should show when it is opened for the user: the
# selection, or failing that the stack being edited.
private function __inspectTarget
   local tObjects
   put the selectedObjects into tObjects
   if tObjects is not empty then return tObjects
   
   local tStack
   put the short name of the topStack into tStack
   if tStack is empty or revIDEStackNameIsIDEStack(tStack) or the mode of stack tStack is not 1 then
      # No editable stack in front: fall back to any stack of the user's.
      put __firstUserStack() into tStack
   end if
   if tStack is empty then return empty
   return the long id of stack tStack
end __inspectTarget

/**
Sent by the toolbar when the tool changes. Going to the browse tool hides
the Project Browser and the inspector, leaving the stack room to run;
any other tool lets them back.
*/
command revIDEDockToolChanged
   revIDEDockToolbarRefresh
   if not revIDEDockIsOn() then exit revIDEDockToolChanged
   
   # Painting does not mark a stack as edited, so a stack that had only
   # been painted on closed without the offer to save. There is no message
   # for a brush stroke, so count choosing a paint tool as an edit.
   if the tool is not among the items of "browse tool,pointer tool,graphic tool" then
      local tStackName
      put the short name of the topStack into tStackName
      if tStackName is not empty and not revIDEStackNameIsIDEStack(tStackName) then
         revIDESetEdited tStackName
      end if
   end if
   
   revIDEDockEnsurePanes
end revIDEDockToolChanged

# True if a docked pane the user opened with no stack open is there, on
# screen or hidden by the Inspectors button.
private function __hasPaneOpenedByUser
   local tStack
   repeat for each line tStack in __dockedStacks()
      if revIDEDockIsDetached(tStack) then next repeat
      if __openedByUser(tStack) then return true
   end repeat
   return false
end __hasPaneOpenedByUser

# The docked inspector is there for as long as it has something to show.
# One left showing a stack that has since been closed is closed too. (A
# detached inspector is the user's to open and close.)
private command __closeInspectorsWithoutTarget
   if revIDEDockIsDetached(kInspectorPrefix) then exit __closeInspectorsWithoutTarget
   local tStack
   repeat for each line tStack in the openStacks
      if not (tStack begins with kInspectorPrefix) then next repeat
      if the mode of stack tStack is 0 then next repeat
      if __isFloatedInspector(tStack) then next repeat
      if not __inspectorHasTarget(tStack) then
         close stack tStack
      end if
   end repeat
end __closeInspectorsWithoutTarget

private command __showPanesHiddenForRun
   local tStack, tHidden
   put sHiddenForRun into tHidden
   put empty into sHiddenForRun
   repeat for each line tStack in tHidden
      if there is a stack tStack and the mode of stack tStack is not 0 then
         show stack tStack
      end if
   end repeat
end __showPanesHiddenForRun

/**
Sent by the toolbar when a stack is created, opened, brought forward or
goes away, since the panes come and go with the user's stacks.
*/
command revIDEDockStackChanged
   if not revIDEDockIsOn() then exit revIDEDockStackChanged
   # The Script Editor builds its autocomplete popups as the user types;
   # the panes are hidden then anyway, so there is nothing to do.
   if __scriptEditorHasFocus() then exit revIDEDockStackChanged
   if "revIDEDockEnsurePanes" is not in the pendingMessages then
      send "revIDEDockEnsurePanes" to me in 200 milliseconds
   end if
end revIDEDockStackChanged

################################################################################
# Panes
################################################################################

private command __layout
   local tMenuBar, tBrowser, tMessageBox, tInspector
   put revIDEPaletteToStackName("menubar") into tMenuBar
   put revIDEPaletteToStackName("project browser") into tBrowser
   put revIDEPaletteToStackName("message box") into tMessageBox
   put __inspectorStack() into tInspector
   if not revIDEDockIsDetached(kInspectorPrefix) then
      __floatOtherInspectors tInspector
   end if

   # The screen the menubar is on, less the system menu bar and Dock.
   local tScreen, tLeft, tTop, tRight, tBottom
   put revIDEStackScreenRect(tMenuBar, true) into tScreen
   if tScreen is "0,0,0,0" then exit __layout
   put item 1 of tScreen into tLeft
   put item 2 of tScreen into tTop
   put item 3 of tScreen into tRight
   put item 4 of tScreen into tBottom

   # The toolbar stands in for the Tools palette, so it is never left open.
   __closeToolsPalette
   __keepToolsPaletteReachable tMenuBar
   
   if __isShowing(tMenuBar) then
      if the width of stack tMenuBar is not tRight - tLeft then
         __relayoutMenubar
      end if
      put the bottom of stack tMenuBar + kDockGap into tTop
   end if

   # Right: the Project Browser above the property inspector, with a
   # divider between them that can be dragged.
   local tHasBrowser, tHasInspector, tBrowserDocked, tInspectorDocked
   put not revIDEDockIsDetached(tBrowser) into tBrowserDocked
   put not revIDEDockIsDetached(kInspectorPrefix) into tInspectorDocked
   # A detached pane has no place in the column.
   if not tInspectorDocked then put empty into tInspector
   put (tBrowserDocked and __isShowing(tBrowser)) into tHasBrowser
   put tInspector is not empty into tHasInspector
   
   # One width for the whole column: what the user has dragged it to (or
   # the default), but never less than the panes need. The inspector says
   # how narrow it can go for what it is showing; that need is never let
   # shrink again once it has grown, so the middle does not keep shifting.
   if sColumnWidth is empty then put 0 into sColumnWidth
   if tHasInspector and there is not a field "noObjects" of stack tInspector then
      # Not while the inspector is showing its "nothing selected" label,
      # as it does for a moment when first opened: that label asks for
      # more width than any real inspector, and the column never narrows
      # again once it has widened.
      put max(sColumnWidth, the minWidth of stack tInspector) into sColumnWidth
   end if
   if tHasBrowser and the mode of stack tBrowser is not 0 then
      # The browser's own minimum follows its header and footer, which
      # grow with the bar size preference. It is only right once the
      # browser is open: just before that (when it is about to be shown)
      # it is whatever was last saved with the stack, and the column
      # never narrows again once it has widened.
      put max(sColumnWidth, the minWidth of stack tBrowser) into sColumnWidth
   end if
   
   local tColumnLeft, tColumnWidth
   put max(__columnWanted(), sColumnWidth) into tColumnWidth
   put min(tColumnWidth, max(kDockRightWidth, tRight - tLeft - kDockMinWell)) into tColumnWidth
   put tRight - tColumnWidth into tColumnLeft
   
   # The divider down the left of the column, which is dragged to change
   # its width. As with the other divider, whatever grows is moved first:
   # when the column narrows that is the space beside it, so the divider
   # goes before the panes; when it widens, after them.
   local tHasColumn, tColumnDividerLeft, tColumnDividerFirst
   put ((tHasBrowser or tHasInspector) and sStagingPanes is not true) into tHasColumn
   put tColumnLeft - kDockDividerHeight into tColumnDividerLeft
   put false into tColumnDividerFirst
   if tHasColumn then
      if there is a stack kDockColumnDividerStack and the mode of stack kDockColumnDividerStack is not 0 \
            and tColumnDividerLeft > the left of stack kDockColumnDividerStack then
         put true into tColumnDividerFirst
         __placeDivider tColumnDividerLeft, tTop, tColumnLeft, tBottom, kDockColumnDividerStack
      else if there is a stack kDockColumnDividerStack and the mode of stack kDockColumnDividerStack is not 0 \
            and tColumnDividerLeft < the left of stack kDockColumnDividerStack then
         # Widening. The divider must lead, or it is seen trailing
         # inside the panes; but moved on its own it would leave the
         # desktop showing between it and them. So it is stretched from
         # where it is going back to where it was, covering the ground
         # the panes are about to take, and narrowed again once they
         # have (below).
         __placeDivider tColumnDividerLeft, tTop, the right of stack kDockColumnDividerStack, tBottom, kDockColumnDividerStack
      end if
   else
      __closeDivider kDockColumnDividerStack
   end if
   
   # The Message Box runs along the bottom as far as the column. If the
   # column is about to widen, the box is drawn back first, so that the
   # panes are never on top of it for a moment.
   if tHasBrowser or tHasInspector then
      __drawBackMessageBox tMessageBox, tColumnDividerLeft - kDockGap
   end if
   
   # The two panes open one after the other, a fraction of a second apart.
   # If each were laid out by what is on screen at that moment, the first
   # to arrive would fill the whole column and then be cut back when the
   # second appeared, which looks like a pane opening, closing and opening
   # again. So when both are due, each takes its own share from the start.
   local tBothDue
   put (tHasBrowser and tHasInspector) into tBothDue
   if not tBothDue and (tHasBrowser or tHasInspector) and __panesWanted() then
      put (tHasInspector or __inspectTarget() is not empty) into tBothDue
   end if
   if not (tBrowserDocked and tInspectorDocked) then put false into tBothDue
   # A Project Browser the user has closed is not on its way: the
   # inspector has the whole column.
   if not tHasBrowser and sBrowserClosedByUser is true then put false into tBothDue
   
   if tBothDue then
      # The divider is where the user put it: the browser ends there and
      # the inspector has everything below, whether or not what it is
      # showing fills that.
      local tDividerTop
      put __dividerTop(tTop, tBottom) into tDividerTop
      
      # While the panes are being opened they are kept off screen, to be
      # brought on together: see revIDEDockEnsurePanes.
      local tShift
      put 0 into tShift
      if sStagingPanes is true then put kDockStagingShift into tShift
      
      # A Project Browser being opened beside an inspector that has the
      # whole column takes a moment to arrive. Were the inspector cut back
      # now, the desktop would show above it until then; so only the
      # browser is placed, it opens over the top of the inspector, and the
      # layout that follows its showing cuts the inspector back.
      local tBrowserOnItsWay
      put (tBrowser is sAboutToShow and tHasInspector and sStagingPanes is not true \
            and (the mode of stack tBrowser is 0 or not the visible of stack tBrowser)) into tBrowserOnItsWay
      
      # The three windows cannot be moved in one step, so the pane that
      # grows goes first: the panes then overlap for a moment rather than
      # showing the desktop between them. Going down that is the browser
      # (the order below); going up it is the inspector.
      local tGoingUp
      put false into tGoingUp
      if tHasBrowser and tHasInspector and sStagingPanes is not true and not tBrowserOnItsWay \
            and tDividerTop < the bottom of stack tBrowser then
         put true into tGoingUp
         __dockPlaceInspector tInspector, tColumnLeft, tDividerTop + kDockDividerHeight, tRight, tBottom
         __placeDivider tColumnLeft, tDividerTop, tRight, tDividerTop + kDockDividerHeight
      end if
      
      if tBrowserOnItsWay then put true into tGoingUp
      
      if tHasBrowser then
         __dockPlace tBrowser, tColumnLeft + tShift, tTop, tRight + tShift, tDividerTop
      end if
      if tHasBrowser and tHasInspector and sStagingPanes is not true and not tGoingUp then
         # Not while staging: the divider opens instantly, so it is left
         # until the panes come on screen.
         __placeDivider tColumnLeft, tDividerTop, tRight, tDividerTop + kDockDividerHeight
      end if
      if tHasInspector and not tGoingUp then
         __dockPlaceInspector tInspector, tColumnLeft + tShift, tDividerTop + kDockDividerHeight, tRight + tShift, tBottom
      end if
   else
      __closeDivider
      if tHasBrowser then
         __dockPlace tBrowser, tColumnLeft, tTop, tRight, tBottom
      else if tHasInspector then
         __dockPlaceInspector tInspector, tColumnLeft, tTop, tRight, tBottom
      end if
   end if
   
   if tHasColumn and not tColumnDividerFirst then
      __placeDivider tColumnDividerLeft, tTop, tColumnLeft, tBottom, kDockColumnDividerStack
   end if
   
   local tWellRight
   put tRight into tWellRight
   if tHasBrowser or tHasInspector then
      put tColumnDividerLeft - kDockGap into tWellRight
   end if

   # Bottom, left of the column: a strip at the height the user has dragged
   # it to, under a divider of its own. The Message Box has the left of
   # it and the script panes (errors, variables, documentation,
   # breakpoints, search results) the right; either has the whole strip
   # when the other is hidden.
   local tHasBox, tHasPanes, tWellBottom, tEditorRight, tEditorBottom
   # The docked editor runs up to the dividers; a stack keeps a gap.
   put tRight into tEditorRight
   if tHasBrowser or tHasInspector then put tColumnDividerLeft into tEditorRight
   put tBottom into tEditorBottom
   put (__isShowing(tMessageBox) and not revIDEDockIsDetached(tMessageBox)) into tHasBox
   put __scriptPanesWanted() into tHasPanes
   put tBottom into tWellBottom
   if tHasBox or tHasPanes then
      local tBoxHeight, tBoxTop, tBoxDividerTop, tBoxRight, tPanesLeft
      if tHasPanes then
         # With the script panes in it: until the user drags the strip,
         # room for the row of tabs and a few lines.
         put __messageHeight(kDockScriptPanesHeight, tBottom - tTop) into tBoxHeight
      else
         put __messageHeight(the height of stack tMessageBox, tBottom - tTop) into tBoxHeight
      end if
      put tBottom - tBoxHeight into tBoxTop
      put tBoxTop - kDockDividerHeight into tBoxDividerTop
      put tWellRight into tBoxRight
      put tLeft into tPanesLeft
      put tLeft into sStripLeft
      put tWellRight into sStripRight
      if tHasBox and tHasPanes then
         put __stripSplit(tLeft, tWellRight) into tBoxRight
         put tBoxRight + kDockDividerHeight into tPanesLeft
      end if
      
      local tDividerFirst
      put false into tDividerFirst
      if there is a stack kDockMessageDividerStack and the mode of stack kDockMessageDividerStack is not 0 then
         if tBoxDividerTop > the top of stack kDockMessageDividerStack then
            # Getting shorter: the divider first.
            put true into tDividerFirst
            __placeDivider tLeft, tBoxDividerTop, tWellRight, tBoxTop, kDockMessageDividerStack
         else if tBoxDividerTop < the top of stack kDockMessageDividerStack then
            # Getting taller: the divider leads, stretched back to where
            # it was, as the column's does.
            __placeDivider tLeft, tBoxDividerTop, tWellRight, the bottom of stack kDockMessageDividerStack, kDockMessageDividerStack
         end if
      end if
      if tHasBox then
         __dockPlace tMessageBox, tLeft, tBoxTop, tBoxRight, tBottom
      end if
      if tHasPanes then
         __placeScriptPanes tPanesLeft, tBoxTop, tWellRight, tBottom
      end if
      if tHasBox and tHasPanes then
         __placeDivider tBoxRight, tBoxTop, tPanesLeft, tBottom, kDockStripDividerStack
      else
         __closeDivider kDockStripDividerStack
      end if
      if not tDividerFirst then
         __placeDivider tLeft, tBoxDividerTop, tWellRight, tBoxTop, kDockMessageDividerStack
      end if
      put tBoxDividerTop - kDockGap into tWellBottom
      put tBoxDividerTop into tEditorBottom
   else
      __closeDivider kDockMessageDividerStack
      __closeDivider kDockStripDividerStack
   end if
   if not tHasPanes then
      __hideScriptPanes
   end if

   # Middle: the Script Editor, when it is docked and showing, has the
   # whole of it, from the toolbar down to the strip; the stack being
   # worked on is behind it.
   local tScript
   put __scriptEditorStack() into tScript
   if tScript is not empty then
      # At a fractional screen scale (Windows at 125%, say) the editor and
      # a divider next to it can round apart by a pixel, which shows what
      # is behind. The dividers are palettes, above the editor, so the
      # editor runs a point under them.
      if the screenPixelScale is not an integer then
         if tEditorRight is not tRight then add 1 to tEditorRight
         if tEditorBottom is not tBottom then add 1 to tEditorBottom
      end if
      __dockPlaceScriptEditor tScript, tLeft, tTop, tEditorRight, tEditorBottom
   end if

   put tLeft, tTop, tWellRight, tWellBottom into sWellRect
   set the windowBoundingRect to sWellRect
end __layout

################################################################################
# Divider between the Project Browser and the inspector
################################################################################

private command __drawBackMessageBox pMessageBox, pRight
   local tRect
   if not __isShowing(pMessageBox) or revIDEDockIsDetached(pMessageBox) then
      exit __drawBackMessageBox
   end if
   if the right of stack pMessageBox > pRight then
      put the rect of stack pMessageBox into tRect
      put pRight into item 3 of tRect
      set the rect of stack pMessageBox to tRect
   end if
   if there is a stack kDockMessageDividerStack and the mode of stack kDockMessageDividerStack is not 0 \
         and the right of stack kDockMessageDividerStack > pRight then
      put the rect of stack kDockMessageDividerStack into tRect
      put pRight into item 3 of tRect
      set the rect of stack kDockMessageDividerStack to tRect
   end if
end __drawBackMessageBox

# Where the Message Box ends and the divider between it and the script
# panes begins, for a strip running from pLeft to pRight: the share the user
# has dragged it to (half to start with), leaving both a usable width.
private function __stripSplit pLeft, pRight
   if sStripFraction is empty then
      put revIDEGetPreference(kDockStripPreference) into sStripFraction
      if sStripFraction is not a number or sStripFraction <= 0 or sStripFraction >= 1 then
         put 0.5 into sStripFraction
      end if
   end if
   local tX
   put pLeft + round((pRight - pLeft - kDockDividerHeight) * sStripFraction) into tX
   put min(tX, pRight - kDockDividerHeight - kDockMinStripPane) into tX
   put max(tX, pLeft + kDockMinStripPane) into tX
   return tX
end __stripSplit

# The width the user has given the column by dragging its divider, or the
# default if they have not.
private function __columnWanted
   if sColumnWanted is empty then
      put revIDEGetPreference(kDockColumnPreference) into sColumnWanted
      if sColumnWanted is not a number or sColumnWanted < kDockRightWidth then
         put kDockRightWidth into sColumnWanted
      end if
   end if
   return sColumnWanted
end __columnWanted

# The height for the Message Box: what the user has dragged it to, or the
# height it has, within what the screen allows.
private function __messageHeight pCurrent, pAvailable
   if sMessageWanted is empty then
      put revIDEGetPreference(kDockMessagePreference) into sMessageWanted
      if sMessageWanted is not a number then put 0 into sMessageWanted
   end if
   local tHeight
   put pCurrent into tHeight
   if sMessageWanted > 0 then
      put sMessageWanted into tHeight
      put min(tHeight, round(pAvailable * 0.7)) into tHeight
   else
      put min(tHeight, round(pAvailable * 0.35)) into tHeight
   end if
   return max(tHeight, kDockMinMessageHeight)
end __messageHeight

# Where the user has put the divider, as a fraction of the column's height.
private function __dividerFraction
   if sDividerFraction is empty then
      put revIDEGetPreference(kDockDividerPreference) into sDividerFraction
      if sDividerFraction is not a number or sDividerFraction <= 0 or sDividerFraction >= 1 then
         put 0.4 into sDividerFraction
      end if
   end if
   return sDividerFraction
end __dividerFraction

# The top of the divider for a column running from pTop to pBottom, keeping
# a usable height for the pane on either side.
private function __dividerTop pTop, pBottom
   local tY
   put pTop + round((pBottom - pTop) * __dividerFraction()) into tY
   put max(tY, pTop + kDockMinPaneHeight) into tY
   put min(tY, pBottom - kDockMinPaneHeight - kDockDividerHeight) into tY
   return tY
end __dividerTop

# Puts the inspector in its pane and makes sure it fills it.
#
# The inspector limits its own height to what it is showing, and puts that
# limit back whenever it is resized, which would leave a hole below it in
# the column. So it is placed normally first, which lets it lay itself out
# (and scroll, if the pane is shorter than its contents). If it then comes
# up short, the limit is lifted and the pane's rect is set again without it
# being told, leaving its background to fill the rest.
private command __dockPlaceInspector pInspector, pLeft, pTop, pRight, pBottom
   __dockPlace pInspector, pLeft, pTop, pRight, pBottom
   
   local tRect
   put pLeft, pTop, pRight, pBottom into tRect
   if the rect of stack pInspector is not tRect then
      __lockMessages
      set the maxHeight of stack pInspector to 65535
      set the rect of stack pInspector to tRect
      __unlockMessages
   end if
end __dockPlaceInspector

private command __placeDivider pLeft, pTop, pRight, pBottom, pStack
   local tRect
   if pStack is empty then put kDockDividerStack into pStack
   if there is not a stack pStack then
      __lockMessages
      reset the templateStack
      create invisible stack pStack
      reset the templateStack
      set the mainStack of stack pStack to the short name of me
      set the decorations of stack pStack to kDockDecorations
      set the resizable of stack pStack to false
      # A divider is thinner than a stack's default minimum size (32).
      # On Linux the engine then asks the window manager, on every
      # geometry event, to make the window that big; under Mutter that
      # never settles, and the IDE could not quit.
      set the minWidth of stack pStack to 1
      set the minHeight of stack pStack to 1
      set the script of stack pStack to __dividerScript(pStack)
      __addDividerCursor pStack
      # Creating a stack opens it as an ordinary (toplevel) window. Close
      # it so that it can be opened as a palette below: in a toplevel
      # window the pointer tool would swallow the clicks.
      close stack pStack
      set the visible of stack pStack to true
      __unlockMessages
   end if
   # Only when it has changed: setting a stack's colour is slow (about 50
   # milliseconds), and this runs for every step of a drag.
   if the backgroundColor of stack pStack is not __dividerColor() then
      set the backgroundColor of stack pStack to __dividerColor()
   end if
   
   put pLeft, pTop, pRight, pBottom into tRect
   if the rect of stack pStack is not tRect then
      set the rect of stack pStack to tRect
   end if
   if the mode of stack pStack is not 4 then
      # A palette, like the panes on either side of it. (It must not be
      # an ordinary toplevel window, where the pointer tool would swallow
      # its clicks.)
      __lockMessages
      if the mode of stack pStack is not 0 then
         close stack pStack
      end if
      palette stack pStack
      __unlockMessages
   end if
   if not the visible of stack pStack then
      show stack pStack
   end if
end __placeDivider

private command __closeDivider pStack
   if pStack is empty then put kDockDividerStack into pStack
   if there is a stack pStack and the mode of stack pStack is not 0 then
      __lockMessages
      # Closing the window in front brings the stack being worked on
      # forward, over the docked Script Editor: put the editor in front
      # first, so that nothing changes places.
      if __scriptEditorStack() is not empty and line 1 of the openStacks is pStack then
         go stack __scriptEditorStack()
      end if
      close stack pStack
      __unlockMessages
   end if
end __closeDivider

private function __dividerColor
   if the systemAppearance is "dark" then
      return "90,90,90"
   end if
   return "170,170,170"
end __dividerColor

# The resize cursors, as PNG images in base64: the engine has none of its
# own on every platform. A cursor has to be an image, so each divider stack
# carries the one it shows, hidden, as its only image.
constant kDividerCursorLeftRight = "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAYAAADgdz34AAAAZUlEQVR42mNgGAXUAP9xAKpagGwPjD04LcAWBIQsIDrY8BlAyAI0efyGk2sBTkvQDafEAgxLsBmOLWViswBdHqsl2CRxYVyG4VNPHwtoGkQ0j2S6JFO6ZDS6FBXDozQdkApnZAMABzCpc8RspeIAAAAASUVORK5CYII="
constant kDividerCursorUpDown = "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAYAAADgdz34AAAAaklEQVR42tWWwQoAIAhD/f+fXlcJKss5addgr1xpZkFhkjHlTOFZJeZUyMqcAjmZpyERcw95PsF0c7BYAiXs1I4lABy0K1GoXDfBPgUOknoBrSVKh/z/O5C2ClmzK2vX5QNHMjIlQz/7bRkHMKlz6sWSCQAAAABJRU5ErkJggg=="

private command __addDividerCursor pStack
   local tWasDefault, tData
   if pStack is kDockColumnDividerStack or pStack is kDockStripDividerStack then
      put kDividerCursorLeftRight into tData
   else
      put kDividerCursorUpDown into tData
   end if
   put the defaultStack into tWasDefault
   set the defaultStack to pStack
   create invisible image "cursor"
   set the text of image "cursor" of stack pStack to base64Decode(tData)
   set the hotSpot of image "cursor" of stack pStack to 12,12
   set the defaultStack to tWasDefault
end __addDividerCursor

private function __dividerScript pStack
   local tWhich
   put "panes" into tWhich
   if pStack is kDockColumnDividerStack then put "column" into tWhich
   if pStack is kDockMessageDividerStack then put "message" into tWhich
   if pStack is kDockStripDividerStack then put "strip" into tWhich
   return "on mouseDown" & return & \
         "   revIDEDockDividerDrag" && quote & tWhich & quote & return & \
         "end mouseDown" & return & return & \
         "on mouseEnter" & return & \
         "   lock cursor" & return & \
         "   if there is an image 1 of me then" & return & \
         "      set the cursor to the id of image 1 of me" & return & \
         "   else" & return & \
         "      set the cursor to hand" & return & \
         "   end if" & return & \
         "end mouseEnter" & return & return & \
         "on mouseLeave" & return & \
         "   unlock cursor" & return & \
         "end mouseLeave" & return
end __dividerScript

/**
Sent by the divider when it is pressed. Follows the mouse until the button
is let go, moving the boundary between the Project Browser and the
inspector, then remembers where it was left.
*/
command revIDEDockDividerDrag pWhich
   if pWhich is "strip" then
      __dragStrip
      exit revIDEDockDividerDrag
   end if
   if pWhich is "column" or pWhich is "message" then
      __dragEdge pWhich
      exit revIDEDockDividerDrag
   end if
   
   local tMenuBar, tScreen, tTop, tBottom, tY, tFraction
   put revIDEPaletteToStackName("menubar") into tMenuBar
   put revIDEStackScreenRect(tMenuBar, true) into tScreen
   put item 2 of tScreen into tTop
   put item 4 of tScreen into tBottom
   if __isShowing(tMenuBar) then
      put the bottom of stack tMenuBar + kDockGap into tTop
   end if
   if tBottom - tTop < kDockMinPaneHeight * 2 then exit revIDEDockDividerDrag
   
   repeat while the mouse is down
      put item 2 of the screenMouseLoc into tY
      put (tY - tTop) / (tBottom - tTop) into tFraction
      put max(0.05, min(0.95, tFraction)) into tFraction
      if tFraction is not sDividerFraction then
         put tFraction into sDividerFraction
         revIDEDockLayout
      end if
      # Each step already takes 25 milliseconds or so to move the three
      # windows, so wait no longer than it takes to hear from the mouse.
      wait 1 milliseconds with messages
   end repeat
   
   unlock cursor
   revIDESetPreference kDockDividerPreference, sDividerFraction
end revIDEDockDividerDrag

# Lets the column go back to the width the user asked for, if what the
# panes once needed has been holding it wider than that: the need is
# worked out again from what they show now.
private command __forgetColumnNeed
   put empty into sColumnWidth
   revIDEDockLayout
end __forgetColumnNeed

# Follows the mouse while the column's divider (pWhich is "column") or the
# Message Box's (pWhich is "message") is dragged, then remembers the size.
private command __dragEdge pWhich
   local tScreen, tSize
   put revIDEStackScreenRect(revIDEPaletteToStackName("menubar"), true) into tScreen
   
   # What the panes need is kept from shrinking so that the middle does
   # not shift as the selection changes; but once the user takes hold of
   # the divider it is worked out afresh, from what the panes show now.
   # Otherwise the column could never again be made narrower than the
   # widest thing the inspector had shown.
   if pWhich is "column" then __forgetColumnNeed
   
   # The panes are resized as the mouse moves. (Having only the divider
   # follow the mouse, with the panes catching up when it paused, was
   # tried: quicker, but the gap it left open looked worse.)
   repeat while the mouse is down
      if pWhich is "column" then
         put item 3 of tScreen - item 1 of the screenMouseLoc - (kDockDividerHeight div 2) into tSize
      else
         put item 4 of tScreen - item 2 of the screenMouseLoc - (kDockDividerHeight div 2) into tSize
      end if
      revIDEDockSetSize pWhich, tSize, false
      wait 1 milliseconds with messages
   end repeat
   
   unlock cursor
   if pWhich is "column" then
      revIDESetPreference kDockColumnPreference, sColumnWanted
   else
      revIDESetPreference kDockMessagePreference, sMessageWanted
   end if
end __dragEdge

# Follows the mouse while the divider between the Message Box and the
# script panes is dragged, then remembers the split.
private command __dragStrip
   repeat while the mouse is down
      if sStripRight - sStripLeft <= kDockDividerHeight then exit repeat
      revIDEDockSetStripSplit (item 1 of the screenMouseLoc - (kDockDividerHeight div 2) - sStripLeft) \
            / (sStripRight - sStripLeft - kDockDividerHeight), false
      wait 1 milliseconds with messages
   end repeat
   unlock cursor
   revIDESetPreference kDockStripPreference, sStripFraction
end __dragStrip

/**
Sets how much of the strip along the bottom the Message Box has, the script
panes taking the rest, as dragging the divider between them does.

pFraction: the Message Box's share of the width, between 0 and 1. The layout
keeps both wide enough to use.
pRemember (optional): false to leave the preference as it is.
*/
command revIDEDockSetStripSplit pFraction, pRemember
   if pFraction is not a number then exit revIDEDockSetStripSplit
   put max(0.05, min(0.95, pFraction)) into pFraction
   if pFraction is not sStripFraction then
      put pFraction into sStripFraction
      revIDEDockLayout
   end if
   if pRemember is not false then
      revIDESetPreference kDockStripPreference, sStripFraction
   end if
end revIDEDockSetStripSplit

/**
Sets the width of the column of panes or the height of the Message Box,
as dragging their dividers does.

pWhich: "column" or "message".
pSize: the width or height in pixels. The layout keeps it within what the
panes need and the screen allows.
pRemember (optional): false to leave the preference as it is.
*/
command revIDEDockSetSize pWhich, pSize, pRemember
   if pSize is not a number then exit revIDEDockSetSize
   put round(pSize) into pSize
   if pWhich is "column" then
      put max(kDockRightWidth, pSize) into pSize
      # While the divider is dragged this was done as it was pressed.
      if pRemember is not false then __forgetColumnNeed
      if pSize is not sColumnWanted then
         put pSize into sColumnWanted
         revIDEDockLayout
      end if
      if pRemember is not false then
         revIDESetPreference kDockColumnPreference, sColumnWanted
      end if
   else if pWhich is "message" then
      put max(kDockMinMessageHeight, pSize) into pSize
      if pSize is not sMessageWanted then
         put pSize into sMessageWanted
         revIDEDockLayout
      end if
      if pRemember is not false then
         revIDESetPreference kDockMessagePreference, sMessageWanted
      end if
   end if
end revIDEDockSetSize

# Moves the divider to a fraction of the column's height (for scripts and
# tests; dragging does the same).
command revIDEDockSetDivider pFraction
   put max(0.05, min(0.95, pFraction)) into sDividerFraction
   revIDEDockLayout
end revIDEDockSetDivider

# Puts a palette in its pane. The palette loses its title bar the first
# time, and what it had is remembered so that undocking can give it back.
private command __dockPlace pStack, pLeft, pTop, pRight, pBottom
   if sDecorationsA[pStack] is empty then
      put the decorations of stack pStack into sDecorationsA[pStack]
      if sDecorationsA[pStack] is empty then
         put "none" into sDecorationsA[pStack]
      else if sDecorationsA[pStack] is kDockDecorations then
         # Already docked, by this library before it was last loaded.
         put "default" into sDecorationsA[pStack]
      end if
   end if
   if the decorations of stack pStack is not kDockDecorations then
      set the decorations of stack pStack to kDockDecorations
   end if
   
   # Every pane is a palette: see __restorePaneMode. The Project Browser
   # is a modeless stack by nature, so if it is already open that way (the
   # layout was switched on with it showing) it is reopened as a palette.
   if the mode of stack pStack is 3 then
      __lockMessages
      palette stack pStack
      __unlockMessages
   end if

   local tRect, tOldWidth, tOldHeight
   put pLeft, pTop, pRight, pBottom into tRect
   if the rect of stack pStack is not tRect then
      put the width of stack pStack into tOldWidth
      put the height of stack pStack into tOldHeight
      set the rect of stack pStack to tRect
      # With messages locked the pane is not told that it has a new size,
      # and lays nothing out again. The inspector opens with messages
      # locked and the layout runs while it does: a Project Browser that
      # was the height of the screen got its new, shorter window then and
      # kept its list at the old height, with the end of it out of sight.
      #
      # Not the pane that is about to be shown, though: it lays itself
      # out as it opens. A new inspector is placed before it has opened,
      # when it has no behavior yet, and its resizeStack calls a handler
      # of the behavior: that failed with "can't find handler". And a
      # pane that fails to lay itself out must not stop the others being
      # placed.
      if the lockMessages and pStack is not sAboutToShow \
            and (the width of stack pStack is not tOldWidth \
            or the height of stack pStack is not tOldHeight) then
         local tError
         try
            dispatch "resizeStack" to stack pStack with the width of stack pStack, \
                  the height of stack pStack, tOldWidth, tOldHeight
         catch tError
         end try
      end if
   end if
end __dockPlace

# Why every pane is a palette, the Project Browser included.
#
# A palette never takes the keyboard from the window being typed in, and the
# IDE already hides palettes while a Script Editor is in front and brings
# them back afterwards. For a while the panes were modeless stacks instead:
# the inspector then took the keyboard from the Script Editor each time the
# IDE refreshed it, which made typing a script impossible, and the panes sat
# on top of the Script Editor because that machinery ignores modeless stacks.
#
# They must all be the same kind, though. macOS hides an application's
# palettes while it is not the active one and the engine puts them back on
# activation, ahead of its ordinary windows; with the inspector a palette
# and the Project Browser modeless, switching back to the IDE showed the
# panes arriving at different moments.
#
# Undocking puts the Project Browser back as a modeless stack.
private command __restorePaneMode pStack
   if pStack is not revIDEPaletteToStackName("project browser") then exit __restorePaneMode
   if the mode of stack pStack is 4 then
      __lockMessages
      modeless stack pStack
      __unlockMessages
   end if
end __restorePaneMode

# True if a stack has no title bar: it is docked, or was made that way.
private function __isUndecorated pStack
   return the decorations of stack pStack is empty or the decorations of stack pStack is kDockDecorations
end __isUndecorated

private command __restoreDecorations pStack
   local tDecorations
   put sDecorationsA[pStack] into tDecorations
   delete variable sDecorationsA[pStack]
   if tDecorations is "none" then
      exit __restoreDecorations
   end if
   if tDecorations is empty then
      # Not docked by this library since it loaded. Leave a stack that
      # still has a title bar alone.
      if not __isUndecorated(pStack) then
         exit __restoreDecorations
      end if
      put "default" into tDecorations
   end if
   if the decorations of stack pStack is not tDecorations then
      set the decorations of stack pStack to tDecorations
   end if
end __restoreDecorations

# Moves any of the user's stacks that sit under a pane into the free space.
# Stacks are moved, never resized. The panes are only on the menubar's
# screen, so a stack on another screen is left where it is.
private command __fitUserStacks
   if sWellRect is empty then exit __fitUserStacks

   local tStack, tRect, tLeft, tTop, tDockScreen
   put the screen of stack revIDEPaletteToStackName("menubar") into tDockScreen
   repeat for each line tStack in the openStacks
      if revIDEStackNameIsIDEStack(tStack) then next repeat
      if the mode of stack tStack is not 1 then next repeat
      if not the visible of stack tStack then next repeat
      if the screen of stack tStack is not tDockScreen then next repeat

      put the rect of stack tStack into tRect
      put item 1 of tRect into tLeft
      put item 2 of tRect into tTop
      if item 3 of tRect > item 3 of sWellRect then
         put item 3 of sWellRect - (item 3 of tRect - item 1 of tRect) into tLeft
      end if
      if item 4 of tRect > item 4 of sWellRect then
         put item 4 of sWellRect - (item 4 of tRect - item 2 of tRect) into tTop
      end if
      put max(tLeft, item 1 of sWellRect) into tLeft
      put max(tTop, item 2 of sWellRect + kDockTitleBarHeight) into tTop
      if tLeft is not item 1 of tRect or tTop is not item 2 of tRect then
         set the topLeft of stack tStack to tLeft, tTop
      end if
   end repeat
end __fitUserStacks

private function __isShowing pStack
   if there is not a stack pStack then return false
   if pStack is sAboutToShow then return true
   return the mode of stack pStack is not 0 and the visible of stack pStack
end __isShowing

# The stacks this library places: the fixed palettes and any inspector.
private function __dockedStacks
   local tStacks, tStack
   put revIDEPaletteToStackName("project browser") into tStacks
   put return & revIDEPaletteToStackName("message box") after tStacks
   repeat for each line tStack in the openStacks
      if tStack begins with kInspectorPrefix then
         put return & tStack after tStacks
      end if
   end repeat
   return tStacks
end __dockedStacks

# The inspector to dock. Only one ever is: the unlocked one, which follows
# the selection, or failing that the first locked one that has not been set
# floating (an inspector locked while it was the only one stays where it is).
# One that is just about to be shown counts too.
private function __inspectorStack
   local tStack, tFirst
   repeat for each line tStack in the openStacks & return & sAboutToShow
      if not (tStack begins with kInspectorPrefix) then next repeat
      if there is not a stack tStack then next repeat
      if not __isShowing(tStack) then next repeat
      if __isFloatedInspector(tStack) then next repeat
      if the cLocked of stack tStack is not true then return tStack
      if tFirst is empty then put tStack into tFirst
   end repeat
   return tFirst
end __inspectorStack

# True for a locked inspector that has been set floating to make way for the
# docked one. It stays an ordinary palette for as long as it is locked.
private function __isFloatedInspector pStack
   if not (pStack begins with kInspectorPrefix) then return false
   if there is not a stack pStack then return false
   return the cDockFloated of stack pStack is true and the cLocked of stack pStack is true
end __isFloatedInspector

# There is room for one inspector in the column. When a locked inspector is
# joined by another (the IDE opens a new one for the next selection), the
# locked one is given its title bar back and set floating, like a detached
# pane. Left where it was, the two sat exactly on top of each other, and
# detaching one left the other stranded over the Project Browser.
private command __floatOtherInspectors pDocked
   if pDocked is empty or there is not a stack pDocked then exit __floatOtherInspectors
   
   # The lock is a getProp of the inspector, so it has to be read with
   # messages on; the flag is a plain property, set with them off.
   local tStack, tCount, tRect, tShift
   if the cDockFloated of stack pDocked is true then
      __lockMessages
      set the cDockFloated of stack pDocked to false
      __unlockMessages
   end if
   put 0 into tCount
   repeat for each line tStack in the openStacks
      if not (tStack begins with kInspectorPrefix) then next repeat
      if tStack is pDocked then next repeat
      if the cLocked of stack tStack is not true then next repeat
      add 1 to tCount
      if the cDockFloated of stack tStack is true then next repeat
      __lockMessages
      set the cDockFloated of stack tStack to true
      if __isUndecorated(tStack) then
         put the rect of stack tStack into tRect
         __restoreDecorations tStack
         put __floatingRect("inspector", tRect) into tRect
         put (tCount - 1) * 24 into tShift
         set the rect of stack tStack to item 1 of tRect - tShift, item 2 of tRect + tShift, \
               item 3 of tRect - tShift, item 4 of tRect + tShift
      end if
      __unlockMessages
      # It has no detach button of its own any more.
      dispatch "generateFrame" to stack tStack
   end repeat
end __floatOtherInspectors

# The toolbar stands in for the IDE's own Tools palette, so that one is
# closed. A plugin that replaces the Tools palette has to take its name
# ("revTools" is assumed all over the IDE), and so used to be closed here
# too, every time the panes were laid out. A stack like that is one the
# user chose to open: it is left alone.
private command __closeToolsPalette
   local tTools
   put revIDEPaletteToStackName("tools") into tTools
   if there is not a stack tTools then exit __closeToolsPalette
   if the mode of stack tTools is 0 then exit __closeToolsPalette
   if not revIDEStackIsBundled(tTools) then exit __closeToolsPalette
   close stack tTools
end __closeToolsPalette

# A plugin standing in for the Tools palette opens where the IDE's palette
# was. With the layout on that can be the top of the screen, where the
# toolbar now is: its title bar is then under the toolbar or the system
# menu bar and it cannot be dragged anywhere else. Such a palette is moved
# to just below the toolbar. One the user has put somewhere is left there.
private command __keepToolsPaletteReachable pMenuBar
   local tTools, tMinTop, tLeft, tRight, tWidth
   put revIDEPaletteToStackName("tools") into tTools
   if there is not a stack tTools then exit __keepToolsPaletteReachable
   if not __isShowing(tTools) or not __isShowing(pMenuBar) then exit __keepToolsPaletteReachable
   if revIDEStackIsBundled(tTools) then exit __keepToolsPaletteReachable

   put the left of stack pMenuBar into tLeft
   put the right of stack pMenuBar into tRight
   put the width of stack tTools into tWidth
   # On another screen it is out of the toolbar's way.
   if the right of stack tTools < tLeft or the left of stack tTools > tRight then
      exit __keepToolsPaletteReachable
   end if

   put the bottom of stack pMenuBar + kDockTitleBarHeight into tMinTop
   __lockMessages
   if the top of stack tTools < tMinTop then
      set the top of stack tTools to tMinTop
   end if
   if the left of stack tTools < tLeft then
      set the left of stack tTools to tLeft
   else if the left of stack tTools > tRight - tWidth then
      set the left of stack tTools to tRight - tWidth
   end if
   __unlockMessages
end __keepToolsPaletteReachable

# The stack whose script holds the drawing and paint settings (colours, line
# size, brush shape) and sets up the template graphic. That is the IDE's
# Tools palette, open or not. If a plugin has replaced it, the palette's
# script is no longer in memory under that name, so it is loaded into a
# stack of the toolbar's own, which is never shown.
private function __toolsScriptStack
   local tTools, tScript
   put revIDEPaletteToStackName("tools") into tTools
   if there is a stack tTools and revIDEStackIsBundled(tTools) then return tTools

   if there is not a stack kToolsScriptStack then
      put URL ("binfile:" & revIDESpecialFolderPath("Toolset") & "/palettes/tools/revtools.livecodescript") into tScript
      put textDecode(tScript, "utf-8") into tScript
      # A script-only stack's file starts with a line naming the stack.
      if word 1 of line 1 of tScript is "script" then delete line 1 of tScript
      __lockMessages
      create invisible stack kToolsScriptStack
      set the script of stack kToolsScriptStack to tScript
      # Only its script is wanted. Closed, it stays in memory.
      close stack kToolsScriptStack
      __unlockMessages
   end if
   return kToolsScriptStack
end __toolsScriptStack

################################################################################
# Script Editor
################################################################################

# The Script Editor can be a pane too. Like the other panes it has a button
# (at the right of its toolbar) that detaches it from the layout or docks it
# again, and the choice is remembered. While it is docked every script opens
# in one editor window, the docked editor, and the middle of the screen
# shows one of two things:
#
# - the Script Editor, filling the middle from the toolbar to the bottom
#   strip. It stays the window it is, without its title bar;
# - the stack being worked on. The editor is hidden, not closed, so it comes
#   back as it was. (The desktop shows round the stack unless the user
#   switches the backdrop on in the View menu. It is not switched on for
#   them: it covers the whole screen, the menu bar and the Dock included.)
#
# The toolbar's Code button switches between the two: it edits the script of
# the selection, and with the editor showing it goes back to the stack.
# Anything else that edits a script shows the editor too.
#
# The editor's bottom area (errors, variables, documentation, breakpoints,
# search results) is a pane of its own, "the script panes", beside the
# Message Box along the bottom. It comes up with the editor and stays when
# the stack is in front, so an error or a variable can be looked at there
# too; Debug in the toolbar hides it. See "Script panes" below.
#
# The docked editor is marked with the custom property cRevDockDocked.
# Detached, editors float as they always have.

/**
Returns true if the Script Editor is docked with the other panes: the docked
layout is on and docking the editor has not been switched off.
*/
function revIDEDockScriptEditorIsOn
   if not revIDEDockIsOn() then return false
   return revIDEGetPreference(kDockScriptPreference) is not false
end revIDEDockScriptEditorIsOn

/**
Docks the Script Editor with the other panes, or lets it float.
*/
command revIDEDockToggleScriptEditor pStack
   revIDEDockSetScriptEditorDocked (revIDEGetPreference(kDockScriptPreference) is false), pStack
end revIDEDockToggleScriptEditor

/**
Returns the preference: true if the Script Editor is to be docked whenever
the docked layout is on.
*/
function revIDEDockScriptEditorPreference
   return revIDEGetPreference(kDockScriptPreference) is not false
end revIDEDockScriptEditorPreference

/**
Docks the Script Editor or detaches it, and remembers which. Sent by the
button at the right of an editor's toolbar. With the docked layout on it
takes effect at once: an open editor is docked, or the docked one floats.

pDocked: true to dock the Script Editor, false to let it float
pStack (optional): the editor window to dock (the one whose button it was);
by default the one in front
*/
command revIDEDockSetScriptEditorDocked pDocked, pStack
   revIDESetPreference kDockScriptPreference, (pDocked is not false)
   if not revIDEDockIsOn() then exit revIDEDockSetScriptEditorDocked
   if pDocked is false then
      __releaseScriptEditors
   else
      # An editor that is open becomes the docked one.
      local tEditor
      if pStack is not empty and there is a stack pStack then
         put the short name of stack pStack into tEditor
      else if revTopMostScriptEditor() is not empty then
         put the short name of revTopMostScriptEditor() into tEditor
      end if
      if tEditor is not empty and __dockedEditor() is empty then
         __adoptEditor tEditor
      end if
   end if
   revIDEDockEnsurePanes
   revIDEDockToolbarRefresh
   __refreshCodeButton
   __refreshEditorButtons
end revIDEDockSetScriptEditorDocked

# Each editor window's detach button says what it will do next.
private command __refreshEditorButtons
   local tStack
   repeat for each line tStack in the openStacks
      if tStack begins with revIDEScriptEditorPrefix() and the mode of stack tStack is not 0 then
         dispatch "seDockButtonUpdate" to stack tStack
         # The Errors pane may be a new one: have it told of any error.
         send "seErrorsRefresh" to stack tStack in 200 milliseconds
      end if
   end repeat
end __refreshEditorButtons

/**
Opens the script of an object in the docked Script Editor and shows it,
with the script panes. Sent by the IDE for everything that edits a script
while the editor is docked.

pObject: the object, as revRuggedId gives it

The result is true if the script is being shown, false if the docked editor
cannot take it (the editor's own scripts), in which case nothing is done.
*/
command revIDEDockEditScript pObject
   if not revIDEDockScriptEditorIsOn() then return false
   local tDocked, tHolder
   put __dockedEditor() into tDocked
   put revScriptEditor(pObject) into tHolder
   
   if tDocked is empty then
      # No docked editor yet. One that is open becomes it (the one that
      # has this script, failing that the one in front); only with none
      # open is a new one made.
      if tHolder is empty and revTopMostScriptEditor() is not empty then
         put the short name of revTopMostScriptEditor() into tHolder
      end if
      if tHolder is empty then
         local tBefore, tCandidate
         put revListScriptEditors() into tBefore
         revEditScriptInNewWindow pObject
         repeat for each line tCandidate in revListScriptEditors()
            if tCandidate is not among the lines of tBefore then
               put the short name of tCandidate into tHolder
               exit repeat
            end if
         end repeat
      end if
      if tHolder is empty then return false
      __adoptEditor tHolder
      put tHolder into tDocked
      put revScriptEditor(pObject) into tHolder
   end if
   
   # The editor does not edit its own scripts: that is left to a window
   # of its own.
   if revTargetStack(pObject) is tDocked then return false
   
   if tHolder is empty then
      # (call, not send: see revIDEEditScriptOfObject.)
      call "revSEAddTargetObject pObject" to stack tDocked
      call "revSESetCurrentObject pObject" to stack tDocked
   else if tHolder is tDocked then
      call "revSESetCurrentObject pObject" to stack tDocked
   else
      # A floating editor, opened before the editor was docked, has it.
      dispatch "revSESetCurrentObject" to stack tHolder with pObject
      toplevel stack tHolder
      return true
   end if
   
   if not the visible of stack tDocked then show stack tDocked
   go stack tDocked
   revIDEDockEnsurePanes
   dispatch "seResizeCardBottom" to stack tDocked
   revIDEDockToolbarRefresh
   __refreshCodeButton
   return true
end revIDEDockEditScript

# Makes an open editor window the docked one.
private command __adoptEditor pStack
   set the cRevDockDocked of stack pStack to true
   if not the visible of stack pStack then show stack pStack
end __adoptEditor

/**
Returns true if a docked Script Editor is what the middle of the screen is
showing.
*/
function revIDEDockScriptEditorIsShowing
   return __scriptEditorStack() is not empty
end revIDEDockScriptEditorIsShowing

/**
Returns true if pStack (a short name) is the docked Script Editor.
*/
function revIDEDockIsDockedEditor pStack
   if pStack is empty then return false
   return pStack is __dockedEditor()
end revIDEDockIsDockedEditor

/**
Sent by the toolbar's Code button while the editor is docked and showing:
goes back to the stack being worked on. (With the editor hidden the button
edits the script of the selection as it always has, which shows it.)
*/
command revIDEDockToggleMiddle
   if not revIDEDockScriptEditorIsOn() then exit revIDEDockToggleMiddle
   if __scriptEditorStack() is not empty then
      revIDEDockHideScriptEditor
   else if __dockedEditor() is not empty then
      revIDEDockShowScriptEditor
   end if
end revIDEDockToggleMiddle

/**
Hides the docked Script Editor, leaving the middle of the screen to the
stack being worked on. The editor stays open.
*/
command revIDEDockHideScriptEditor
   local tStack
   put __scriptEditorStack() into tStack
   if tStack is not empty then
      hide stack tStack
   end if
   if __firstUserStack() is not empty then
      go stack __firstUserStack()
   end if
   revIDEDockEnsurePanes
   __refreshCodeButton
end revIDEDockHideScriptEditor

# The toolbar's Code button is on while the docked editor is showing.
private command __refreshCodeButton
   local tMenuBar
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is a stack tMenuBar and the mode of stack tMenuBar is not 0 then
      dispatch "updateButtonState" to stack tMenuBar
   end if
end __refreshCodeButton

/**
Brings back the docked Script Editor if revIDEDockHideScriptEditor hid it.
*/
command revIDEDockShowScriptEditor
   if not revIDEDockScriptEditorIsOn() then exit revIDEDockShowScriptEditor
   local tStack
   put line 1 of __hiddenEditors() into tStack
   if tStack is not empty then
      show stack tStack
      go stack tStack
   else if __scriptEditorStack() is not empty then
      go stack __scriptEditorStack()
   end if
   revIDEDockEnsurePanes
   __refreshCodeButton
end revIDEDockShowScriptEditor

# The docked editor, if it is open and hidden.
private function __hiddenEditors
   local tStack
   put __dockedEditor() into tStack
   if tStack is empty or the visible of stack tStack then return empty
   return tStack
end __hiddenEditors

# The short name of the editor window that is docked (showing or hidden),
# or empty.
private function __dockedEditor
   local tStack
   repeat for each line tStack in the openStacks
      if not (tStack begins with revIDEScriptEditorPrefix()) then next repeat
      if the mode of stack tStack is 0 then next repeat
      if the cRevDockDocked of stack tStack is true then return tStack
   end repeat
   return empty
end __dockedEditor

# The docked Script Editor if it is what the middle is showing, or empty.
private function __scriptEditorStack
   if not revIDEDockScriptEditorIsOn() then return empty
   local tStack
   put __dockedEditor() into tStack
   if tStack is empty then return empty
   if not the visible of stack tStack or the iconic of stack tStack then return empty
   return tStack
end __scriptEditorStack

# Puts the Script Editor in its pane. As with a palette, its title bar goes
# the first time and is remembered. Messages are locked for that: taking
# the title bar off reopens the window, and the editor must not take it
# for being opened afresh. They are on for the rect, so that it lays its
# own controls out.
private command __dockPlaceScriptEditor pStack, pLeft, pTop, pRight, pBottom
   if sDecorationsA[pStack] is empty then
      put the decorations of stack pStack into sDecorationsA[pStack]
      if sDecorationsA[pStack] is empty or sDecorationsA[pStack] is kDockDecorations then
         put "default" into sDecorationsA[pStack]
      end if
   end if
   if the decorations of stack pStack is not kDockDecorations then
      __lockMessages
      set the decorations of stack pStack to kDockDecorations
      __unlockMessages
   end if
   
   local tRect
   put pLeft, pTop, pRight, pBottom into tRect
   if the rect of stack pStack is not tRect then
      set the rect of stack pStack to tRect
   end if
   
   # The editor lays itself out when it is resized, but not if that
   # happens while it is still being opened. Its code area runs to its
   # right edge, so if it does not, have it lay itself out now.
   if there is a group "Editor" of stack pStack \
         and the right of group "Editor" of stack pStack is not the width of stack pStack then
      dispatch "actionResizeStack" to stack pStack
   end if
end __dockPlaceScriptEditor

# Gives every Script Editor this library docked its title bar back and puts
# it where it was when it floated.
# A Script Editor that has just been let go keeps to the space between the
# toolbar and the bottom of the working area (above the macOS Dock or the
# taskbar), and to the left of the pane column, which stays and would cover
# it: its title bar below the toolbar, its bottom edge on screen. It is
# moved, and made smaller only if it is bigger than that space.
private command __fitFloatingEditor pStack
   local tMenuBar, tScreen, tRect, tFrame, tAbove, tBelow, tMinTop, tMaxBottom, tHeight
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is not a stack tMenuBar or the mode of stack tMenuBar is 0 then exit __fitFloatingEditor
   if the screen of stack pStack is not the screen of stack tMenuBar then exit __fitFloatingEditor
   put revIDEStackScreenRect(tMenuBar, true) into tScreen
   put the rect of stack pStack into tRect
   # The title bar, and the menu bar a window has on Windows and Linux,
   # are outside the stack's rect.
   put the effective rect of stack pStack into tFrame
   put item 2 of tRect - item 2 of tFrame into tAbove
   put item 4 of tFrame - item 4 of tRect into tBelow
   if tAbove is not a number or tAbove < kDockTitleBarHeight then put kDockTitleBarHeight into tAbove
   if tBelow is not a number or tBelow < 0 then put 0 into tBelow
   put the bottom of stack tMenuBar + tAbove into tMinTop
   put item 4 of tScreen - tBelow into tMaxBottom
   if tMaxBottom - tMinTop < 200 then exit __fitFloatingEditor
   put min(item 4 of tRect - item 2 of tRect, tMaxBottom - tMinTop) into tHeight
   if item 2 of tRect < tMinTop then
      put tMinTop into item 2 of tRect
   else if item 2 of tRect + tHeight > tMaxBottom then
      put tMaxBottom - tHeight into item 2 of tRect
   end if
   put item 2 of tRect + tHeight into item 4 of tRect
   # Clear of the pane column.
   local tMaxRight, tWidth
   put item 3 of tScreen into tMaxRight
   if there is a stack kDockColumnDividerStack and the mode of stack kDockColumnDividerStack is not 0 \
         and the visible of stack kDockColumnDividerStack then
      put the left of stack kDockColumnDividerStack into tMaxRight
   end if
   if tMaxRight - item 1 of tScreen >= 300 and item 3 of tRect > tMaxRight then
      put min(item 3 of tRect - item 1 of tRect, tMaxRight - item 1 of tScreen) into tWidth
      put tMaxRight - tWidth into item 1 of tRect
      put tMaxRight into item 3 of tRect
   end if
   if the rect of stack pStack is not tRect then
      set the rect of stack pStack to tRect
   end if
end __fitFloatingEditor

command revIDEDockFitFloatingEditor pStack
   if not revIDEDockIsOn() then exit revIDEDockFitFloatingEditor
   if there is not a stack pStack or the mode of stack pStack is 0 then exit revIDEDockFitFloatingEditor
   if revIDEDockIsDockedEditor(pStack) then exit revIDEDockFitFloatingEditor
   __fitFloatingEditor pStack
end revIDEDockFitFloatingEditor

private command __releaseScriptEditors
   local tStack, tHidden
   put __hiddenEditors() into tHidden
   repeat for each line tStack in the openStacks
      if not (tStack begins with revIDEScriptEditorPrefix()) then next repeat
      set the cRevDockDocked of stack tStack to false
      if sDecorationsA[tStack] is empty then next repeat
      __lockMessages
      __restoreDecorations tStack
      __unlockMessages
      revIDEPositionPalette tStack
      __fitFloatingEditor tStack
      # And again once the window has its title bar: on Windows and Linux
      # its height is only known then.
      send "revIDEDockFitFloatingEditor tStack" to me in 400 milliseconds
   end repeat
   # One hidden behind the stack would otherwise stay hidden.
   repeat for each line tStack in tHidden
      show stack tStack
   end repeat
   # Each editor has its own bottom area again.
   __deleteScriptPanes
   repeat for each line tStack in the openStacks
      if tStack begins with revIDEScriptEditorPrefix() and the mode of stack tStack is not 0 then
         dispatch "seResizeCardBottom" to stack tStack
      end if
   end repeat
end __releaseScriptEditors

################################################################################
# Script panes
################################################################################

# The bottom area of the Script Editor as a pane. It is a stack of this
# library's making, holding copies of the template editor's "Pane Tabs" and
# "Panes" groups and its "Templates" card. It is a substack of the Script
# Editor's main stack, as the editors are, and its behaviour
# (revsedockpanesbehavior) passes what the panes ask of "their" editor on to
# the editor in use. While it exists every editor sends what it has for its
# bottom area here and hides its own (sePanes in the editor's stack
# behaviour).

/**
Returns the name of the stack that holds the script panes, or empty if the
Script Editor is not docked (each editor then has its own bottom area).
*/
function revIDEDockScriptPanesStack
   if not revIDEDockScriptEditorIsOn() then return empty
   if there is not a stack kDockScriptPanesStack then return empty
   return kDockScriptPanesStack
end revIDEDockScriptPanesStack

/**
Returns the name of the Script Editor stack the script panes work with: the
one showing, failing that one hidden behind the stack, failing that any that
is open. Empty if there is none.
*/
function revIDEDockCurrentEditor
   if not revIDEDockScriptEditorIsOn() then return empty
   return __dockedEditor()
end revIDEDockCurrentEditor

/**
Returns true if the script panes are on screen.
*/
function revIDEDockScriptPanesShowing
   return __scriptPanesWanted()
end revIDEDockScriptPanesShowing

/**
Shows or hides the script panes. Sent by the toolbar's Debug button and by
the button at the end of the panes' own row of tabs.
*/
command revIDEDockToggleScriptPanes
   if not revIDEDockScriptEditorIsOn() then exit revIDEDockToggleScriptPanes
   # Only until the IDE is quit: the panes start hidden every time.
   put not __scriptPanesChosen() into sScriptPanesShown
   put false into sScriptPanesForError
   revIDEDockEnsurePanes
   revIDEDockToolbarRefresh
   __refreshEditorButtons
end revIDEDockToggleScriptPanes

/**
Brings the script panes back if they are hidden. Sent by the panes when they
have something to show: an error, or the results of a search.
*/
command revIDEDockShowScriptPanes
   if __scriptPanesChosen() then exit revIDEDockShowScriptPanes
   # Until the user hides them, or the IDE is next started: they are
   # hidden unless the user asks for them.
   put true into sScriptPanesForError
   if "revIDEDockEnsurePanes" is not in the pendingMessages then
      send "revIDEDockEnsurePanes" to me in 0 milliseconds
   end if
   send "revIDEDockToolbarRefresh" to me in 10 milliseconds
end revIDEDockShowScriptPanes

# True if the panes are to be shown: the user switched them on (Debug in the
# toolbar), or an error brought them up. They start hidden.
private function __scriptPanesChosen
   if sScriptPanesForError is true then return true
   return sScriptPanesShown is true
end __scriptPanesChosen

private function __scriptPanesWanted
   if not revIDEDockScriptEditorIsOn() then return false
   if there is not a stack kDockScriptPanesStack then return false
   # Not on their own: only with the editor or a stack to go with.
   if __scriptEditorStack() is empty and not __hasUserStack() then return false
   return __scriptPanesChosen()
end __scriptPanesWanted

# Makes the stack that holds the script panes, if it is not there yet.
private command __ensureScriptPanes
   if there is a stack kDockScriptPanesStack then exit __ensureScriptPanes
   if there is not a stack "revNewScriptEditor" then exit __ensureScriptPanes
   if there is not a stack "revSETemplate" of stack "revNewScriptEditor" then exit __ensureScriptPanes
   
   local tTemplate, tStack, tWasDefault, tScript
   put the long id of stack "revSETemplate" of stack "revNewScriptEditor" into tTemplate
   put the defaultStack into tWasDefault
   
   __lockMessages
   reset the templateStack
   create invisible stack kDockScriptPanesStack
   reset the templateStack
   put the long id of stack kDockScriptPanesStack into tStack
   set the name of card 1 of tStack to "Main"
   set the decorations of tStack to kDockDecorations
   set the resizable of tStack to false
   set the minWidth of tStack to 1
   set the minHeight of tStack to 1
   
   copy group "Pane Tabs" of card "Main" of tTemplate to card "Main" of tStack
   copy group "Panes" of card "Main" of tTemplate to card "Main" of tStack
   copy card "Templates" of tTemplate to tStack
   
   # A pane that has something to show asks to be made tall enough. Here
   # that means being shown, if the user has hidden the panes.
   put the script of group "Panes" of card "Main" of tStack into tScript
   replace "command expandCurrentPane" & return with \
         "command expandCurrentPane" & return & "   revIDEDockShowScriptPanes" & return in tScript
   set the script of group "Panes" of card "Main" of tStack to tScript
   
   # The button that hides the panes, at the end of the row of tabs.
   set the defaultStack to kDockScriptPanesStack
   reset the templateButton
   create button "dockPanesHide" in card "Main" of tStack
   set the style of button "dockPanesHide" of card "Main" of tStack to "transparent"
   set the showName of button "dockPanesHide" of card "Main" of tStack to true
   set the label of button "dockPanesHide" of card "Main" of tStack to numToCodepoint(215)
   set the traversalOn of button "dockPanesHide" of card "Main" of tStack to false
   set the toolTip of button "dockPanesHide" of card "Main" of tStack to \
         "Hide these panes (Debug in the toolbar brings them back)"
   set the defaultStack to tWasDefault
   
   # Creating a stack opens it. It is opened again, as a palette, when it
   # is first placed.
   if the mode of stack kDockScriptPanesStack is not 0 then
      close stack kDockScriptPanesStack
   end if
   set the style of stack kDockScriptPanesStack to "palette"
   set the visible of stack kDockScriptPanesStack to true
   
   # A substack of the Script Editor, so that the panes reach the
   # editor's preferences and icons as they did in an editor window.
   set the mainStack of stack kDockScriptPanesStack to "revNewScriptEditor"
   set the behavior of stack kDockScriptPanesStack to the long id of stack revIDEScriptEditorBehavior("dockpanes")
   __unlockMessages
   put false into sScriptPanesReady
end __ensureScriptPanes

# Puts the script panes in their place in the strip, as a palette like the
# other panes.
private command __placeScriptPanes pLeft, pTop, pRight, pBottom
   local tRect
   put pLeft, pTop, pRight, pBottom into tRect
   if the rect of stack kDockScriptPanesStack is not tRect then
      __lockMessages
      set the rect of stack kDockScriptPanesStack to tRect
      __unlockMessages
   end if
   if the mode of stack kDockScriptPanesStack is not 4 then
      __lockMessages
      if the mode of stack kDockScriptPanesStack is not 0 then
         close stack kDockScriptPanesStack
      end if
      palette stack kDockScriptPanesStack
      if the short name of this card of stack kDockScriptPanesStack is not "Main" then
         go card "Main" of stack kDockScriptPanesStack
      end if
      __unlockMessages
   end if
   if not the visible of stack kDockScriptPanesStack then
      show stack kDockScriptPanesStack
   end if
   if sScriptPanesReady is not true then
      # Not until the stack is open: the panes build their lists from
      # templates, which fails in a closed stack.
      put true into sScriptPanesReady
      dispatch "dockPanesInitialize" to stack kDockScriptPanesStack
   end if
   dispatch "dockPanesLayout" to stack kDockScriptPanesStack
end __placeScriptPanes

private command __hideScriptPanes
   if there is not a stack kDockScriptPanesStack then exit __hideScriptPanes
   if the mode of stack kDockScriptPanesStack is 0 then
      # Hidden from the start. The docked editor still sends the panes its
      # errors and refreshes, so they are opened, out of sight, and set up.
      __lockMessages
      set the visible of stack kDockScriptPanesStack to false
      palette stack kDockScriptPanesStack
      if the short name of this card of stack kDockScriptPanesStack is not "Main" then
         go card "Main" of stack kDockScriptPanesStack
      end if
      __unlockMessages
   else if the visible of stack kDockScriptPanesStack then
      hide stack kDockScriptPanesStack
   end if
   if sScriptPanesReady is not true then
      put true into sScriptPanesReady
      dispatch "dockPanesInitialize" to stack kDockScriptPanesStack
   end if
end __hideScriptPanes

private command __deleteScriptPanes
   if there is a stack kDockScriptPanesStack then
      __lockMessages
      delete stack kDockScriptPanesStack
      __unlockMessages
   end if
end __deleteScriptPanes

################################################################################
# Toolbar
################################################################################################################################################################
# Toolbar
################################################################################

private command __relayoutMenubar
   local tMenuBar
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is a stack tMenuBar and the mode of stack tMenuBar is not 0 then
      dispatch "layoutMenu" to stack tMenuBar
   end if
end __relayoutMenubar

# name, label and the tool whose icon stands for the group
private function __toolbarItems
   # Run before Edit, the order they have in the Tools palette.
   return "dockBrowse,Run,com.livecode.tool.Browse" & return & \
         "dockPointer,Edit,com.livecode.tool.Pointer" & return & \
         "scriptPanes,Debug,svg:bug" & return & \
         "buttons,Buttons,com.livecode.interface.classic.Button" & return & \
         "fields,Fields,com.livecode.interface.classic.Field" & return & \
         "controls,Controls,com.livecode.interface.classic.Slider" & return & \
         "widgets,Widgets,svg:puzzle piece" & return & \
         "vectors,Vectors,com.livecode.interface.classic.RectangleGraphic" & return & \
         "paint,Paint,com.livecode.tool.Pencil" & return & \
         "invisibles,Invisibles,svg:eye open" & return & \
         "standaloneSettings,Standalone,svg:cogs" & return & \
         "buildStandalone,Build,svg:cube" & return & \
         "panels,Inspectors,menubar:Inspector"
end __toolbarItems

/**
Called by the menubar's layoutMenu once its own buttons are placed.

Adds the tool buttons to the right of them while the docked layout is on,
and removes them when it is off. The result is the width the menubar stack
should have.

pMenuBar: the long id of the menubar stack
pLeft: where the menubar's own buttons end
pTop: the top of the toolbar's buttons
pPanelsLeft: where the menubar has left room for the Inspectors button,
at the start of the toolbar
*/
command revIDEDockLayoutToolbar pMenuBar, pLeft, pTop, pPanelsLeft, pDebugLeft
   # The menubar stack can be locked against changes (cantModify), which
   # stops controls being created in it or deleted from it.
   local tCantModify
   put the cantModify of pMenuBar into tCantModify
   
   if not revIDEDockIsOn() then
      if there is a group kToolbarGroup of pMenuBar then
         set the cantModify of pMenuBar to false
         delete group kToolbarGroup of pMenuBar
         set the cantModify of pMenuBar to tCantModify
      end if
      return pLeft
   end if

   # A toolbar built with other buttons than it has now is built again.
   if there is a group kToolbarGroup of pMenuBar \
         and (there is not a button "scriptPanes" of group kToolbarGroup of pMenuBar \
         or there is a button "scriptEditor" of group kToolbarGroup of pMenuBar) then
      set the cantModify of pMenuBar to false
      delete group kToolbarGroup of pMenuBar
      set the cantModify of pMenuBar to tCantModify
   end if
   if there is not a group kToolbarGroup of pMenuBar then
      set the cantModify of pMenuBar to false
      __buildToolbar pMenuBar
      set the cantModify of pMenuBar to tCantModify
   end if

   local tLeft, tLine, tName, tButton, tWidth
   set the lockLoc of group kToolbarGroup of pMenuBar to false
   
   # The buttons follow the View menu's Toolbar Text and Toolbar Icons, as
   # the menubar's own buttons do: name, icon, or both, and the height to
   # suit.
   local tShowIcons, tShowText, tHeight, tMinWidth
   __applyToolbarMode pMenuBar
   put __toolbarShowIcons() into tShowIcons
   put __toolbarShowText() into tShowText
   put __toolbarButtonHeight() into tHeight
   put __toolbarMinWidth() into tMinWidth
   
   # On a narrow screen (1280 points across, say) the toolbar does not
   # have room for everything. The buttons at the end, which have menu
   # items too, are left out one at a time until the rest fit: Build
   # first, then Standalone, then Invisibles.
   local tScreenRect, tAvailable, tNeeded, tLeftOut, tOptional
   put revIDEStackScreenRect(the short name of pMenuBar, true) into tScreenRect
   put item 3 of tScreenRect - item 1 of tScreenRect into tAvailable
   put pLeft + kToolbarPadding * 4 into tNeeded
   repeat for each line tLine in __toolbarItems()
      put item 1 of tLine into tName
      if tName is "panels" then next repeat
      if tName is "scriptPanes" and pDebugLeft is a number then next repeat
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      add max(the formattedWidth of button tName of group kToolbarGroup of pMenuBar, tMinWidth) to tNeeded
   end repeat
   repeat for each item tOptional in "buildStandalone,standaloneSettings,invisibles"
      if tNeeded <= tAvailable then exit repeat
      if there is not a button tOptional of group kToolbarGroup of pMenuBar then next repeat
      subtract max(the formattedWidth of button tOptional of group kToolbarGroup of pMenuBar, tMinWidth) from tNeeded
      put tOptional & comma after tLeftOut
   end repeat
   
   put pLeft into tLeft
   __placeSeparator pMenuBar, 1, tLeft, pTop
   add kToolbarPadding to tLeft
   repeat for each line tLine in __toolbarItems()
      put item 1 of tLine into tName
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      put the long id of button tName of group kToolbarGroup of pMenuBar into tButton
      put max(the formattedWidth of tButton, tMinWidth) into tWidth
      if tName is "panels" then
         # This one has a place of its own: see below.
         next repeat
      end if
      if tName is among the items of tLeftOut then
         hide tButton
         if there is a widget (tName & "_icon") of group kToolbarGroup of pMenuBar then
            hide widget (tName & "_icon") of group kToolbarGroup of pMenuBar
         end if
         next repeat
      end if
      # Debug goes where the menubar has left room for it, next to Code.
      local tAfter
      put empty into tAfter
      if tName is "scriptPanes" and pDebugLeft is a number then
         put tLeft into tAfter
         put pDebugLeft into tLeft
      end if
      show tButton
      if there is a widget (tName & "_icon") of group kToolbarGroup of pMenuBar then
         # An icon drawn by a widget: the button is only the label.
         set the visible of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to tShowIcons
         if tShowIcons and tShowText then
            # The label goes below the icon. (One pixel up, which puts
            # it level with those of the buttons that have an image for
            # an icon.)
            set the rect of tButton to tLeft, pTop + tHeight - 18, tLeft + tWidth, pTop + tHeight - 1
            set the rect of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to \
                  tLeft + tWidth div 2 - 12, pTop + 4, tLeft + tWidth div 2 + 12, pTop + 24
         else
            # Icon alone (the button, showing nothing, stays behind it
            # to be clicked and to anchor a popover) or name alone.
            set the rect of tButton to tLeft, pTop, tLeft + tWidth, pTop + tHeight
            if tShowIcons then
               set the rect of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to \
                     tLeft + tWidth div 2 - 12, pTop + 3, tLeft + tWidth div 2 + 12, pTop + 23
            end if
         end if
      else
         set the rect of tButton to tLeft, pTop, tLeft + tWidth, pTop + tHeight
      end if
      add tWidth to tLeft
      if tAfter is not empty then put tAfter into tLeft
      if tName is "scriptPanes" then
         __placeSeparator pMenuBar, 2, tLeft, pTop
         add kToolbarPadding to tLeft
      else if tName is "paint" then
         if the number of items of tLeftOut is 3 then
            # Nothing follows, so no divider either.
            if there is an image "dockDivide3" of group kToolbarGroup of pMenuBar then
               hide image "dockDivide3" of group kToolbarGroup of pMenuBar
            end if
         else
            __placeSeparator pMenuBar, 3, tLeft, pTop
            add kToolbarPadding to tLeft
         end if
      end if
   end repeat
   __refreshToolbar pMenuBar

   local tScreen, tBarWidth
   put revIDEStackScreenRect(the short name of pMenuBar, true) into tScreen
   put item 3 of tScreen - item 1 of tScreen into tBarWidth
   
   # The Inspectors button (which shows and hides the Project Browser and
   # the inspector) goes first in the toolbar, where the menubar has left
   # room for it, next to the Message Box button: the two that show and
   # hide things together.
   if there is a button "panels" of group kToolbarGroup of pMenuBar then
      put the long id of button "panels" of group kToolbarGroup of pMenuBar into tButton
      put revIDEDockPanelsButtonWidth(pMenuBar) into tWidth
      if pPanelsLeft is a number then
         set the rect of tButton to pPanelsLeft, pTop, pPanelsLeft + tWidth, pTop + tHeight
      else
         add kToolbarPadding to tLeft
         set the rect of tButton to tLeft, pTop, tLeft + tWidth, pTop + tHeight
         add tWidth to tLeft
      end if
   end if
   __refreshToolbar pMenuBar
   
   return max(tLeft + kToolbarPadding, tBarWidth)
end revIDEDockLayoutToolbar

/**
Returns the width the Inspectors button needs, for the menubar to leave
room for it. Builds the toolbar's buttons if they are not there yet.
*/
function revIDEDockDebugButtonWidth pMenuBar
   get revIDEDockPanelsButtonWidth(pMenuBar)
   if there is not a button "scriptPanes" of group kToolbarGroup of pMenuBar then return 0
   return max(the formattedWidth of button "scriptPanes" of group kToolbarGroup of pMenuBar, __toolbarMinWidth())
end revIDEDockDebugButtonWidth

function revIDEDockPanelsButtonWidth pMenuBar
   local tCantModify
   if there is not a group kToolbarGroup of pMenuBar then
      put the cantModify of pMenuBar into tCantModify
      set the cantModify of pMenuBar to false
      __buildToolbar pMenuBar
      set the cantModify of pMenuBar to tCantModify
   end if
   if there is not a button "panels" of group kToolbarGroup of pMenuBar then return 0
   __applyToolbarMode pMenuBar
   return max(the formattedWidth of button "panels" of group kToolbarGroup of pMenuBar, __toolbarMinWidth())
end revIDEDockPanelsButtonWidth

# Whether the toolbar shows icons and names: the View menu's Toolbar Icons
# and Toolbar Text. With both off the menubar hides the toolbar altogether.
private function __toolbarShowIcons
   return revIDEGetPreference("cToolbarIcons") is not false
end __toolbarShowIcons

private function __toolbarShowText
   return revIDEGetPreference("cToolbarText") is not false
end __toolbarShowText

# The heights the menubar gives its own buttons in each case.
private function __toolbarButtonHeight
   if __toolbarShowIcons() and __toolbarShowText() then return kToolbarButtonHeight
   if __toolbarShowIcons() then return 26
   return 14
end __toolbarButtonHeight

private function __toolbarMinWidth
   if __toolbarShowIcons() and not __toolbarShowText() then return 40
   return kToolbarMinButtonWidth
end __toolbarMinWidth

# Has each button show its name, its icon or both, so that the widths the
# buttons then ask for are right for the layout.
private command __applyToolbarMode pMenuBar
   local tLine, tName, tButton, tShowIcons, tShowText
   put __toolbarShowIcons() into tShowIcons
   put __toolbarShowText() into tShowText
   repeat for each line tLine in __toolbarItems()
      put item 1 of tLine into tName
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      put the long id of button tName of group kToolbarGroup of pMenuBar into tButton
      if the showName of tButton is not tShowText then set the showName of tButton to tShowText
      if the showIcon of tButton is not tShowIcons then set the showIcon of tButton to tShowIcons
   end repeat
end __applyToolbarMode

# Puts one of the dividers at the left edge of a gap in the toolbar. It
# borrows the image the menubar uses for its own dividers, so it matches
# them in light and dark mode.
private command __placeSeparator pMenuBar, pIndex, pLeft, pTop
   local tName, tSource, tImage
   put "dockDivide" & pIndex into tName
   if there is not an image tName of group kToolbarGroup of pMenuBar then
      exit __placeSeparator
   end if
   put the long id of image tName of group kToolbarGroup of pMenuBar into tImage
   
   if the systemAppearance is "dark" then
      put "Divide1-DM" into tSource
   else
      put "Divide1" into tSource
   end if
   if there is an image tSource of group "toolbar" of pMenuBar then
      if the filename of tImage is not the filename of image tSource of group "toolbar" of pMenuBar then
         set the filename of tImage to the filename of image tSource of group "toolbar" of pMenuBar
      end if
   end if
   set the rect of tImage to 0, 0, kToolbarDividerWidth, kToolbarDividerHeight
   set the topLeft of tImage to pLeft + kToolbarPadding div 2 - kToolbarDividerWidth div 2, pTop
   set the visible of tImage to true
end __placeSeparator

private command __buildToolbar pMenuBar
   local tOldDefault, tLine, tName, tLabel, tIconFile, tImage
   put the defaultStack into tOldDefault
   set the defaultStack to the short name of pMenuBar

   reset the templateGroup
   reset the templateButton
   reset the templateImage
   create group kToolbarGroup
   create group "dockIcons" in group kToolbarGroup

   set the showName of the templateButton to true
   set the style of the templateButton to "transparent"
   set the threeD of the templateButton to false
   set the borderWidth of the templateButton to 0
   set the margins of the templateButton to "4,0,4,1"
   set the traversalOn of the templateButton to false
   set the autoHilite of the templateButton to false
   set the resizeQuality of the templateImage to "best"
   set the visible of the templateImage to false

   repeat for each line tLine in __toolbarItems()
      put item 1 of tLine into tName
      put item 2 of tLine into tLabel
      if item 3 of tLine begins with "svg:" or item 3 of tLine begins with "menubar:" then
         # Drawn by a widget, or borrowed from one of the menubar's own
         # buttons in __refreshToolbar.
         put empty into tIconFile
      else
         put __toolbarIconFile(tName, item 3 of tLine) into tIconFile
      end if

      create button tName in group kToolbarGroup
      set the label of it to tLabel
      set the toolTip of it to __toolbarToolTip(tName)
      if item 3 of tLine begins with "svg:" then
         # No image for this one: draw the icon with an SVG icon widget.
         create widget (tName & "_icon") as "com.livecode.widget.svgpath" in group kToolbarGroup
         set the iconPresetName of widget (tName & "_icon") of group kToolbarGroup to char 5 to -1 of item 3 of tLine
         set the toolTip of widget (tName & "_icon") of group kToolbarGroup to __toolbarToolTip(tName)
      end if
      if tIconFile is not empty then
         create image tName in group "dockIcons" of group kToolbarGroup
         put the long id of it into tImage
         set the id of tImage to revIDENewIconID()
         put the long id of image tName of group "dockIcons" of group kToolbarGroup into tImage
         set the filename of tImage to tIconFile
         revIDEResizeImageInBounds tImage, 40, 20
         set the icon of button tName of group kToolbarGroup to the id of tImage
      end if
   end repeat

   reset the templateButton
   reset the templateImage

   create image "dockDivide1" in group kToolbarGroup
   create image "dockDivide2" in group kToolbarGroup
   create image "dockDivide3" in group kToolbarGroup
   
   set the script of group kToolbarGroup to __toolbarScript()
   send "dockSubscribe" to group kToolbarGroup
   set the defaultStack to tOldDefault
end __buildToolbar

private function __toolbarToolTip pName
   switch pName
      case "dockPointer"
         return "Pointer Tool - Select and edit objects"
      case "dockBrowse"
         return "Browse Tool - Your stack is running and can be interacted with"
      case "buttons"
         return "Add a button"
      case "fields"
         return "Add a field"
      case "controls"
         return "Add a menu, scrollbar, image, player or data grid"
      case "widgets"
         return "Add a widget"
      case "vectors"
         return "Add or draw a graphic"
      case "paint"
         return "Paint on an image"
      case "scriptPanes"
         return "Show or hide the errors, variables, documentation, breakpoints and search results"
      case "invisibles"
         return "Show Invisible Objects"
      case "standaloneSettings"
         return "Standalone Application Settings"
      case "buildStandalone"
         return "Save As Standalone Application"
      case "panels"
         return "Show or hide the Project Browser and the inspector"
   end switch
   return empty
end __toolbarToolTip

# The icon for a toolbar button: the named tool's, or failing that the icon
# of the first tool in the group.
private function __toolbarIconFile pName, pTypeID
   local tFile, tItemsA, tOrder
   if pTypeID is not empty then
      put revIDEThemePath() & slash & pTypeID & ".icon.png" into tFile
      if there is a file tFile then return tFile
   end if
   if pName begins with "dock" then return empty

   put __groupItems(pName) into tItemsA
   put __orderedKeys(pName, tItemsA) into tOrder
   if tOrder is empty then return empty
   return __iconFile(line 1 of tOrder, tItemsA[line 1 of tOrder])
end __toolbarIconFile

private function __toolbarScript
   return "on mouseUp" & return & \
         "   local tName" & return & \
         "   put the short name of the target into tName" & return & \
         "   if word 1 of the target is" && quote & "widget" & quote && "and tName ends with" && quote & "_icon" & quote && "then" & return & \
         "      delete char -5 to -1 of tName" & return & \
         "   else if word 1 of the target is not" && quote & "button" & quote && "then" & return & \
         "      exit mouseUp" & return & \
         "   end if" & return & \
         "   if there is a button tName of me then" & return & \
         "      revIDEDockToolbarClicked tName, the long id of button tName of me" & return & \
         "   end if" & return & \
         "end mouseUp" & return & return & \
         "on ideToggleChanged" & return & \
         "   revIDEDockToolbarRefresh" & return & \
         "end ideToggleChanged" & return & return & \
         "on ideToolChanged" & return & \
         "   revIDEDockToolChanged" & return & \
         "end ideToolChanged" & return & return & \
         "on ideNewStack" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideNewStack" & return & return & \
         "on ideOpenStack" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideOpenStack" & return & return & \
         "on ideResumeStack" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideResumeStack" & return & return & \
         "on ideExtensionsChanged" & return & \
         "   revIDEDockPopoverInvalidate" && quote & "widgets" & quote & return & \
         "end ideExtensionsChanged" & return & return & \
         "on idePreferenceOfSetChanged pSet, pPreference" & return & \
         "   if pPreference is" && quote & "uservisible" & quote && "then" & return & \
         "      revIDEDockPopoverInvalidate" && quote & "widgets" & quote & return & \
         "   end if" & return & \
         "end idePreferenceOfSetChanged" & return & return & \
         "on ideStackDeleted" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideStackDeleted" & return & return & \
         "on ideDestroyStack" & return & \
         "   revIDEDockStackChanged" & return & \
         "end ideDestroyStack" & return & return & \
         "on dockSubscribe" & return & \
         "   revIDESubscribe" && quote & "ideToolChanged" & quote & return & \
         "   revIDESubscribe" && quote & "ideNewStack" & quote & return & \
         "   revIDESubscribe" && quote & "ideOpenStack" & quote & return & \
         "   revIDESubscribe" && quote & "ideResumeStack" & quote & return & \
         "   revIDESubscribe" && quote & "ideExtensionsChanged" & quote & return & \
         "   revIDESubscribe" && quote & "idePreferenceOfSetChanged" & quote & return & \
         "   revIDESubscribe" && quote & "ideStackDeleted" & quote & return & \
         "   revIDESubscribe" && quote & "ideDestroyStack" & quote & return & \
         "   revIDESubscribe" && quote & "ideToggleChanged:showInvisibles" & quote & return & \
         "end dockSubscribe" & return
end __toolbarScript

/**
Sent by the toolbar's tool buttons.
*/
command revIDEDockToolbarClicked pName, pButton
   switch pName
      case "dockPointer"
         __closePopover
         revIDESetTool "pointer tool"
         break
      case "dockBrowse"
         __closePopover
         revIDESetTool "browse tool"
         break
      case "scriptPanes"
         __closePopover
         revIDEDockToggleScriptPanes
         break
      case "invisibles"
         __closePopover
         revIDEToggle "Show Invisible Objects"
         break
      case "standaloneSettings"
         __closePopover
         if __userStack() is empty then
            beep
         else
            revIDEStandaloneSettingsForStack __userStack()
         end if
         break
      case "buildStandalone"
         __closePopover
         if __userStack() is empty then
            beep
         else
            revIDESaveAsStandalone __userStack()
         end if
         break
      case "panels"
         __closePopover
         revIDEDockTogglePanes
         break
      default
         # A disabled button takes no click, but the icon of the Widgets
         # button is a widget of its own and still does.
         if __hasUserStack() then
            __togglePopover pName, pButton
         end if
         break
   end switch
   revIDEDockToolbarRefresh
end revIDEDockToolbarClicked

# The long id of the stack being worked on, or empty if the front stack is
# one of the IDE's own.
private function __userStack
   local tStack
   put the short name of the topStack into tStack
   if tStack is empty or revIDEStackNameIsIDEStack(tStack) then return empty
   return the long id of stack tStack
end __userStack

/**
Sent by the toolbar when it has been moved. Where the toolbar has a title
bar and can be dragged (Windows and Linux), the panes follow it: to another
screen, or down if it is moved down. The layout is done once the dragging
has paused, not for every step of it.
*/
local sToolbarDragLaidOut

command revIDEDockToolbarMoved
   if not revIDEDockIsOn() or sLayingOut is true then exit revIDEDockToolbarMoved
   put false into sToolbarDragLaidOut
   if "revIDEDockToolbarSettled" is not in the pendingMessages then
      send "revIDEDockToolbarSettled" to me in 250 milliseconds
   end if
end revIDEDockToolbarMoved

/**
The toolbar has stopped moving. While the mouse button is still held, the
panes are laid out where the toolbar has paused. Once it is let go, the
toolbar is put at the left edge of the screen it was dropped on, so that it
never lies across two screens, and takes that screen's width.
*/
command revIDEDockToolbarSettled
   if not revIDEDockIsOn() then exit revIDEDockToolbarSettled
   if the mouse is down then
      if sToolbarDragLaidOut is not true then
         put true into sToolbarDragLaidOut
         revIDEDockLayout
      end if
      if "revIDEDockToolbarSettled" is not in the pendingMessages then
         send "revIDEDockToolbarSettled" to me in 250 milliseconds
      end if
      exit revIDEDockToolbarSettled
   end if
   __snapToolbarToScreen
   revIDEDockLayout
end revIDEDockToolbarSettled

# The screen is the one under the pointer when the toolbar was dropped by
# its title bar. A toolbar wider than the screen it is being brought back
# to would otherwise count as still on the wider one, having most of its
# width there. Moved some other way, it is the screen most of it is on.
private command __snapToolbarToScreen
   local tMenuBar, tScreen, tMouse, tIndex, tRect
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if not __isShowing(tMenuBar) then exit __snapToolbarToScreen
   # EXPERIMENT: inside the frame window the toolbar belongs to the frame.
   if revIDEDockFrameRect() is not empty then
      __frameMenubarHome
      exit __snapToolbarToScreen
   end if
   put the screen of stack tMenuBar into tScreen
   put the screenMouseLoc into tMouse
   if item 1 of tMouse >= the left of stack tMenuBar \
         and item 1 of tMouse <= the right of stack tMenuBar \
         and item 2 of tMouse >= the top of stack tMenuBar - 60 \
         and item 2 of tMouse <= the bottom of stack tMenuBar then
      repeat with tIndex = 1 to the number of lines of the screenRects
         if tMouse is within line tIndex of the screenRects then
            put tIndex into tScreen
            exit repeat
         end if
      end repeat
   end if
   put line tScreen of the working screenRects into tRect
   if tRect is empty then exit __snapToolbarToScreen
   if the left of stack tMenuBar is not item 1 of tRect then
      set the left of stack tMenuBar to item 1 of tRect
   end if
end __snapToolbarToScreen

/**
Shows which of the Edit and Run tools is chosen, and disables the groups of
tools while there is no stack to add a control to.
*/
command revIDEDockToolbarRefresh
   local tMenuBar
   put revIDEPaletteToStackName("menubar") into tMenuBar
   if there is a stack tMenuBar then
      __refreshToolbar the long id of stack tMenuBar
   end if
end revIDEDockToolbarRefresh

private command __refreshToolbar pMenuBar
   if there is not a group kToolbarGroup of pMenuBar then exit __refreshToolbar

   # Without the lock every property set below redraws the toolbar, which
   # is as wide as the screen: over a tenth of a second on each click of a
   # tool button, before its popover showed.
   lock screen
   local tName, tChosen
   repeat for each item tName in "dockPointer,dockBrowse"
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      if tName is "dockPointer" then
         put the tool is "pointer tool" into tChosen
      else
         put the tool is "browse tool" into tChosen
      end if
      if tChosen then
         set the textStyle of button tName of group kToolbarGroup of pMenuBar to "bold"
      else
         set the textStyle of button tName of group kToolbarGroup of pMenuBar to empty
      end if
      __tintForDarkMode the long id of button tName of group kToolbarGroup of pMenuBar
   end repeat
   
   
   # Icons drawn by widgets take the toolbar's icon colour. Invisibles is a
   # switch: while invisible objects are showing, its icon is in the
   # edition colour and its label is bold.
   local tColor
   # The Inspectors button takes over the icon of the menubar's Inspector
   # button, which is hidden while docked, in its light or dark version.
   # It is dimmed while the panes are switched off.
   if there is a button "panels" of group kToolbarGroup of pMenuBar then
      local tIconName
      put "Inspector" into tIconName
      if the systemAppearance is "dark" then put "Inspector-DM" into tIconName
      if there is an image tIconName of group "icons" of pMenuBar then
         set the icon of button "panels" of group kToolbarGroup of pMenuBar to the id of image tIconName of group "icons" of pMenuBar
      end if
      if revIDEGetPreference(kDockPanesPreference) is true then
         set the blendLevel of button "panels" of group kToolbarGroup of pMenuBar to 55
      else
         set the blendLevel of button "panels" of group kToolbarGroup of pMenuBar to 0
      end if
      
      # The panes only show when there is a stack to work on, or the user
      # opened one without, and the tool is not the browse tool. At other
      # times the button would change nothing on screen, so it is
      # disabled, not left looking clickable.
      if (__hasUserStack() or __hasPaneOpenedByUser()) and the tool is not "browse tool" then
         enable button "panels" of group kToolbarGroup of pMenuBar
      else
         disable button "panels" of group kToolbarGroup of pMenuBar
         set the blendLevel of button "panels" of group kToolbarGroup of pMenuBar to 70
      end if
      __tintDisabledForDarkMode the long id of button "panels" of group kToolbarGroup of pMenuBar
   end if
   
   # The groups of tools add a control to the stack being worked on, so
   # with no stack open they are disabled.
   local tHasStack
   put __hasUserStack() into tHasStack
   repeat for each item tName in kToolbarToolGroups
      if there is not a button tName of group kToolbarGroup of pMenuBar then next repeat
      set the enabled of button tName of group kToolbarGroup of pMenuBar to tHasStack
      if tHasStack then
         set the blendLevel of button tName of group kToolbarGroup of pMenuBar to 0
      else
         set the blendLevel of button tName of group kToolbarGroup of pMenuBar to 60
      end if
      if there is a widget (tName & "_icon") of group kToolbarGroup of pMenuBar then
         if tHasStack then
            set the blendLevel of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to 0
         else
            set the blendLevel of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to 60
         end if
         __tintDisabledForDarkMode the long id of widget (tName & "_icon") of group kToolbarGroup of pMenuBar, not tHasStack
      end if
      __tintDisabledForDarkMode the long id of button tName of group kToolbarGroup of pMenuBar
   end repeat
   
   # Debug only works while the editor is docked.
   if there is a button "scriptPanes" of group kToolbarGroup of pMenuBar then
      set the enabled of button "scriptPanes" of group kToolbarGroup of pMenuBar to revIDEDockScriptEditorIsOn()
   end if
   
   local tSwitchOn
   repeat for each item tName in "scriptPanes,invisibles,standaloneSettings,buildStandalone"
      if there is not a widget (tName & "_icon") of group kToolbarGroup of pMenuBar then next repeat
      put __toolbarIconColor() into tColor
      if tName is among the items of "invisibles,scriptPanes" then
         put the showInvisibles into tSwitchOn
         if tName is "scriptPanes" then put revIDEDockScriptPanesShowing() into tSwitchOn
         if tSwitchOn then
            put revIDEColor("edition_color") into tColor
            set the textStyle of button tName of group kToolbarGroup of pMenuBar to "bold"
         else
            set the textStyle of button tName of group kToolbarGroup of pMenuBar to empty
         end if
      end if
      set the foregroundColor of widget (tName & "_icon") of group kToolbarGroup of pMenuBar to tColor
   end repeat
   unlock screen
end __refreshToolbar

private function __toolbarIconColor
   if the systemAppearance is "dark" then
      return "215,215,215"
   end if
   return "60,60,60"
end __toolbarIconColor

# The pointer, browse and drawing tools have small black icons, which cannot
# be seen on a dark background. In dark mode they are drawn in the light icon
# colour by a colour overlay, as the Tools palette does for its own.
private command __tintForDarkMode pObject
   if the systemAppearance is "dark" then
      set the colorOverlay["color"] of pObject to __iconColor()
      set the colorOverlay["blendMode"] of pObject to "normal"
      set the colorOverlay["opacity"] of pObject to 255
   else
      set the colorOverlay of pObject to empty
   end if
end __tintForDarkMode

# A disabled button's name is drawn in the engine's mid grey, and a blend
# level on top of that fades name and icon almost into a dark toolbar. In
# dark mode a disabled item is instead drawn whole, name and icon, in one
# lighter grey by a colour overlay, with no blend level. pDisabled is given
# for a widget icon, which is not itself disabled; a button's own state is
# used otherwise.
private command __tintDisabledForDarkMode pObject, pDisabled
   if pDisabled is empty then put the disabled of pObject into pDisabled
   if pDisabled and the systemAppearance is "dark" then
      set the blendLevel of pObject to 0
      set the colorOverlay["color"] of pObject to "150,150,150"
      set the colorOverlay["blendMode"] of pObject to "normal"
      set the colorOverlay["opacity"] of pObject to 255
   else
      set the colorOverlay of pObject to empty
   end if
end __tintDisabledForDarkMode

private function __iconColor
   if the systemAppearance is "dark" then
      return "200,200,200"
   end if
   return "100,100,100"
end __iconColor

################################################################################
# Tool groups
################################################################################

# The tools in a group, as the same arrays the Tools palette is built from.
private function __groupItems pGroup
   local tAllA, tItemsA, tKey
   switch pGroup
      case "buttons"
      case "fields"
      case "controls"
         put revIDEClassicControls() into tAllA
         repeat for each key tKey in tAllA
            if __classicGroup(tAllA[tKey]["type"]) is pGroup then
               put tAllA[tKey] into tItemsA[tKey]
            end if
         end repeat
         break
      case "widgets"
         put revIDEWidgets() into tItemsA
         break
      case "vectors"
         # Ready-made shapes first, then the tools for drawing a graphic
         # by hand on a row of their own, then what they draw with: the
         # fill colour, the line colour and the line size, as in the Tools
         # palette. (A graphic that exists is changed in the inspector.)
         put revIDEGraphics() into tItemsA
         put revIDEGraphicTools() into tAllA
         repeat for each key tKey in tAllA
            put tAllA[tKey] into tItemsA[tKey]
            add 100 to tItemsA[tKey]["order"]
            put true into tItemsA[tKey]["dockNewRow"]
         end repeat
         put revIDEGraphicToolControllers() into tAllA
         repeat for each key tKey in tAllA
            put tAllA[tKey] into tItemsA[tKey]
            add 200 to tItemsA[tKey]["order"]
            put true into tItemsA[tKey]["dockSetting"]
         end repeat
         break
      case "paint"
         # Only the tools that paint freehand. Painting shapes and curves
         # onto an image is left to the Vectors group's graphics.
         put revIDEPaintTools() into tItemsA
         delete variable tItemsA["com.livecode.tool.Polygon"]
         repeat for each key tKey in tItemsA
            if tItemsA[tKey]["tool"] is "curve tool" then
               delete variable tItemsA[tKey]
            end if
         end repeat
         __addPaintSettings tItemsA
         break
   end switch

   # Leave out anything the Tools palette would not show or cannot make.
   local tKeys
   put the keys of tItemsA into tKeys
   repeat for each line tKey in tKeys
      if tItemsA[tKey]["userVisible"] is false \
            or tItemsA[tKey]["status"] is "error" then
         delete variable tItemsA[tKey]
      end if
   end repeat
   return tItemsA
end __groupItems

# The settings that go with the paint tools, after the tools themselves and
# on a row of their own: the two colours, the line size (the width the pencil
# draws with) and the brush shape, using the Tools palette's own dialogs. Paint has no object for the inspector to show, so
# these can only be set here.
private command __addPaintSettings @xItemsA
   local tOptionsA, tKey
   put revIDEPaintToolControllers() into tOptionsA
   repeat for each key tKey in tOptionsA
      if tOptionsA[tKey]["tool"] is not among the items of \
            "paint fill color tool,paint line color tool,paint line size tool,paint brush pattern tool" then
         next repeat
      end if
      put tOptionsA[tKey] into xItemsA[tKey]
      add 100 to xItemsA[tKey]["order"]
      put true into xItemsA[tKey]["dockSetting"]
   end repeat
end __addPaintSettings

private function __classicGroup pType
   switch pType
      case "button"
         return "buttons"
      case "field"
         return "fields"
   end switch
   return "controls"
end __classicGroup

private function __orderedKeys pGroup, pItemsA
   local tOrder
   put the keys of pItemsA into tOrder
   if pGroup is "widgets" then
      sort lines of tOrder by pItemsA[each]["title"]
   else
      sort lines of tOrder numeric ascending by pItemsA[each]["order"]
   end if
   return tOrder
end __orderedKeys

private function __iconFile pTypeID, pItemA
   local tTypeID, tFile
   put item 1 of pTypeID into tTypeID
   if pItemA["icon"] is not empty then return pItemA["icon"]
   put revIDEThemePath() & slash & tTypeID & ".icon.png" into tFile
   if there is a file tFile then return tFile
   return revIDEDefaultExtensionIcon("widget")
end __iconFile

private function __itemTitle pTypeID, pItemA
   local tTitle
   put pItemA["title"] into tTitle
   if tTitle is empty and pItemA["dockSetting"] is true then
      # "Set graphic fill color" -> "Fill Color"
      local tWord
      put pItemA["tooltip"] into tTitle
      repeat for each item tWord in "Set ,number of ,graphic ,paint "
         replace tWord with empty in tTitle
      end repeat
      repeat with tWord = 1 to the number of words of tTitle
         put toUpper(char 1 of word tWord of tTitle) into char 1 of word tWord of tTitle
      end repeat
      return tTitle
   end if
   if tTitle is empty then
      put pItemA["tooltip"] into tTitle
      set the itemDelimiter to " - "
      put item 1 of tTitle into tTitle
      set the itemDelimiter to comma
   end if
   if tTitle is empty then
      put item 1 of pTypeID into tTitle
      set the itemDelimiter to "."
      put the last item of tTitle into tTitle
      set the itemDelimiter to comma
   end if
   return tTitle
end __itemTitle

################################################################################
# Popover
################################################################################

# There are two popover stacks, used in turn. On macOS a popover that has
# been closed is closed again about half a second later, when the system
# reports that it has gone, and that second close also takes down the stack
# if it has been shown again in the meantime: clicking one group's button
# while another group's popover was open showed the new popover and then
# lost it. So a popover that has only just closed is left alone, and the
# next one is shown with the other stack.
private function __popoverStack
   if sPopoverStack is empty then put kPopoverStack into sPopoverStack
   return sPopoverStack
end __popoverStack

private function __popoverStacks
   return kPopoverStack & return & kPopoverStack & "2"
end __popoverStacks

private command __usePopoverStackNotJustClosed
   local tOther
   if there is not a stack __popoverStack() then exit __usePopoverStackNotJustClosed
   if the mode of stack __popoverStack() is 0 \
         and (sPopoverClosedAt is empty or the milliseconds - sPopoverClosedAt >= kPopoverSettle) then
      exit __usePopoverStackNotJustClosed
   end if
   repeat for each line tOther in __popoverStacks()
      if tOther is not sPopoverStack then
         put tOther into sPopoverStack
         exit repeat
      end if
   end repeat
end __usePopoverStackNotJustClosed

private command __closePopover
   local tStack
   repeat for each line tStack in __popoverStacks()
      if there is a stack tStack and the mode of stack tStack is not 0 then
         close stack tStack
      end if
   end repeat
end __closePopover

/**
Sent by the popover as it closes, however it was closed.
*/
command revIDEDockPopoverClosed
   put the milliseconds into sPopoverClosedAt
end revIDEDockPopoverClosed

private command __togglePopover pGroup, pAnchor
   local tWasOpen, tWasGroup
   put false into tWasOpen
   if there is a stack __popoverStack() then
      put the cDockGroup of stack __popoverStack() into tWasGroup
      if the mode of stack __popoverStack() is not 0 then
         put true into tWasOpen
         close stack __popoverStack()
      else if sPopoverClosedAt is not empty and the milliseconds - sPopoverClosedAt < 400 then
         # The click on the button is what just dismissed it.
         put true into tWasOpen
      end if
   end if
   if tWasOpen and tWasGroup is pGroup then
      exit __togglePopover
   end if

   __usePopoverStackNotJustClosed
   __fillPopover pGroup
   if the result is 0 then
      beep
      exit __togglePopover
   end if
   # The engine attaches a popover to whichever window has the keyboard
   # focus, so give the toolbar the focus first. Without this the popover
   # is positioned against the stack being edited and does not appear.
   go stack revIDEPaletteToStackName("menubar")
   popover stack __popoverStack() anchored to pAnchor edge "bottom"
end __togglePopover

# Gets the popover ready to show a group of tools. The result is the number
# of tools in it.
#
# The popover stack has one card, with a scrolling group of cells for each
# group of tools ("items_buttons", "items_widgets" and so on). A group's
# cells are built the first time it is asked for and kept; after that,
# showing it is only a matter of making its group the visible one. They are
# built again when what they show may have changed: see __popoverSignature
# and revIDEDockPopoverInvalidate.
#
# (Groups on one card, not a card each: a closed stack's card can only be
# changed by going to it, which opens the stack as an ordinary window.)
private command __fillPopover pGroup
   local tOldDefault, tItemsA, tOrder, tItems, tStack
   put "items_" & pGroup into tItems
   put __popoverStack() into tStack
   
   if sPopoverBuiltA[tStack][pGroup]["signature"] is __popoverSignature() \
         and there is a stack tStack then
      if there is a group tItems of stack tStack then
         __showPopoverGroup pGroup
         return sPopoverBuiltA[tStack][pGroup]["count"]
      end if
   end if
   
   put __groupItems(pGroup) into tItemsA
   put __orderedKeys(pGroup, tItemsA) into tOrder
   if tOrder is empty then return 0

   put the defaultStack into tOldDefault
   lock screen
   __lockMessages
   if there is not a stack tStack then
      reset the templateStack
      create invisible stack tStack
      reset the templateStack
      set the mainStack of stack tStack to the short name of me
      set the script of stack tStack to __popoverStackScript()
      # Creating a stack opens it as an ordinary window, which is why it
      # is created invisible. It has to be visible to show as a popover,
      # but making it visible while it is still open puts that ordinary
      # window on screen for a moment: the first popover of a session
      # appeared, vanished and appeared again. So close it first.
      close stack tStack
      set the visible of stack tStack to true
   end if
   set the defaultStack to tStack

   if there is a group tItems then
      delete group tItems
   end if
   reset the templateGroup
   reset the templateField
   reset the templateImage
   create group tItems
   set the showBorder of group tItems to false
   # A scrolling group starts its contents at its margins, wherever they
   # were placed, so the space round the cells has to be given as margins.
   set the margins of group tItems to (kPopoverMargin + 2) & comma & kPopoverTopMargin & comma & 0 & comma & kPopoverMargin
   # Fix the group in place before filling it. An unlocked group takes its
   # rect from its contents, and moving it afterwards drags them with it.
   set the lockLoc of group tItems to true
   set the rect of group tItems to 0, 0, kPopoverColumns * kPopoverCellWidth + kPopoverMargin * 2, kPopoverMaxHeight

   set the traversalOn of the templateField to false
   set the threeD of the templateField to false
   set the showBorder of the templateField to false
   set the showFocusBorder of the templateField to false
   set the opaque of the templateField to false
   set the lockText of the templateField to true
   set the textAlign of the templateField to "center"
   set the textSize of the templateField to 10
   set the dontWrap of the templateField to false
   set the resizeQuality of the templateImage to "best"

   local tIconColor
   put __iconColor() into tIconColor

   local tCount, tKey, tCell, tLeft, tTop, tTitle, tIcon, tToolType
   put 0 into tCount
   local tSection, tLastSection
   repeat for each line tKey in tOrder
      # The drawing tools of a group start on a row of their own, and so
      # do its settings.
      if tItemsA[tKey]["dockSetting"] is true then
         put "settings" into tSection
      else if tItemsA[tKey]["dockNewRow"] is true then
         put "row" into tSection
      else
         put empty into tSection
      end if
      if tSection is not tLastSection then
         put tSection into tLastSection
         put ((tCount + kPopoverColumns - 1) div kPopoverColumns) * kPopoverColumns into tCount
      end if
      put kPopoverMargin + (tCount mod kPopoverColumns) * kPopoverCellWidth into tLeft
      put kPopoverTopMargin + (tCount div kPopoverColumns) * kPopoverCellHeight into tTop
      add 1 to tCount

      put __itemTitle(tKey, tItemsA[tKey]) into tTitle
      if tTitle ends with "Graphic" and the length of tTitle > 7 then
         # "RectangleGraphic", "Curve Graphic": they are all graphics here.
         delete char -7 to -1 of tTitle
         if the last char of tTitle is space then delete the last char of tTitle
      end if
      create group ("cell" && tCount) in group tItems
      put the long id of it into tCell
      set the margins of tCell to 0

      # What to do when the cell is clicked
      put tItemsA[tKey]["type"] into tToolType
      if tToolType is not among the items of "tool,paint tool,graphic tool,option" then
         put "create" into tToolType
      end if
      set the cDockKind of tCell to tToolType
      set the cDockTypeID of tCell to item 1 of tKey
      set the cDockToolName of tCell to tItemsA[tKey]["tool"]
      set the cDockStyle of tCell to tItemsA[tKey]["properties"]["style"]["default"]
      set the cDockName of tCell to tItemsA[tKey]["properties"]["name"]["default"]

      if tItemsA[tKey]["svgicon"] is not empty then
         create widget "icon" as "com.livecode.widget.svgpath" in tCell
         put the long id of it into tIcon
         set the foregroundColor of tIcon to tIconColor
         set the iconPath of tIcon to tItemsA[tKey]["svgicon"]
         set the rect of tIcon to tLeft + 28, tTop + 6, tLeft + kPopoverCellWidth - 28, tTop + 30
      else
         create image "icon" in tCell
         put the long id of it into tIcon
         set the filename of tIcon to __iconFile(tKey, tItemsA[tKey])
         revIDEResizeImageInBounds tIcon, 44, 24
         set the loc of tIcon to tLeft + kPopoverCellWidth div 2, tTop + 18
         if tToolType is "graphic tool" then
            __tintForDarkMode tIcon
         end if
         if sOptionColorsA[pGroup][tItemsA[tKey]["tool"]] is not empty then
            # A colour setting shows the colour chosen, as in the Tools palette.
            set the colorOverlay["color"] of tIcon to sOptionColorsA[pGroup][tItemsA[tKey]["tool"]]
            set the colorOverlay["blendMode"] of tIcon to "multiply"
         end if
      end if
      set the toolTip of tIcon to tItemsA[tKey]["tooltip"]

      create field "title" in tCell
      set the text of it to tTitle
      set the toolTip of it to tItemsA[tKey]["tooltip"]
      set the rect of it to tLeft + 2, tTop + 32, tLeft + kPopoverCellWidth - 2, tTop + kPopoverCellHeight

      __createPopoverCatcher tCell, tLeft, tTop, tItemsA[tKey]["tooltip"]
   end repeat

   # Fill the rest of the last row, so that it scrolls the list too.
   local tSpare
   put tCount into tSpare
   repeat while tSpare mod kPopoverColumns is not 0
      __createPopoverCatcher the long id of group tItems, \
            kPopoverMargin + (tSpare mod kPopoverColumns) * kPopoverCellWidth, \
            kPopoverTopMargin + (tSpare div kPopoverColumns) * kPopoverCellHeight
      add 1 to tSpare
   end repeat

   reset the templateField
   reset the templateImage

   # Size the popover to its contents, and scroll what does not fit.
   local tRows, tContentHeight, tWidth, tHeight
   put (tCount + kPopoverColumns - 1) div kPopoverColumns into tRows
   put tRows * kPopoverCellHeight + kPopoverTopMargin + kPopoverMargin into tContentHeight
   put kPopoverColumns * kPopoverCellWidth + kPopoverMargin * 2 into tWidth
   put min(tContentHeight, kPopoverMaxHeight) into tHeight
   if tContentHeight > tHeight then
      add 16 to tWidth
   end if
   set the rect of group tItems to 0, 0, tWidth, tHeight
   set the vScrollbar of group tItems to (tContentHeight > tHeight)
   set the vScroll of group tItems to 0
   set the script of group tItems to __popoverItemsScript()
   
   put __popoverSignature() into sPopoverBuiltA[tStack][pGroup]["signature"]
   put tCount into sPopoverBuiltA[tStack][pGroup]["count"]
   put tWidth into sPopoverBuiltA[tStack][pGroup]["width"]
   put tHeight into sPopoverBuiltA[tStack][pGroup]["height"]
   __showPopoverGroup pGroup

   __unlockMessages
   unlock screen
   set the defaultStack to tOldDefault
   return tCount
end __fillPopover

# An unseen widget the size of a cell, on top of what is in it. The engine
# only reports the scroll wheel when the mouse is over a widget: not over a
# field, and not over the space between controls. With one of these over
# every cell the wheel scrolls the list wherever the mouse is in the grid,
# and a click anywhere in a cell picks its tool.
private command __createPopoverCatcher pOwner, pLeft, pTop, pToolTip
   create widget "catcher" as "com.livecode.widget.svgpath" in pOwner
   set the iconPath of it to "M0,0"
   set the blendLevel of it to 100
   set the toolTip of it to pToolTip
   set the rect of it to pLeft, pTop, pLeft + kPopoverCellWidth, pTop + kPopoverCellHeight
end __createPopoverCatcher

# Makes one group of tools the one the popover shows, and sizes the popover
# to it. Works on the closed stack, so nothing appears on screen.
private command __showPopoverGroup pGroup
   local tOther, tStack
   put __popoverStack() into tStack
   lock screen
   repeat for each key tOther in sPopoverBuiltA[tStack]
      if there is a group ("items_" & tOther) of stack tStack then
         set the visible of group ("items_" & tOther) of stack tStack to (tOther is pGroup)
      end if
   end repeat
   set the cDockGroup of stack tStack to pGroup
   set the width of stack tStack to sPopoverBuiltA[tStack][pGroup]["width"]
   set the height of stack tStack to sPopoverBuiltA[tStack][pGroup]["height"]
   unlock screen
end __showPopoverGroup

# What a built group of tools depends on, apart from its list of tools: the
# icons are tinted for light or dark mode.
private function __popoverSignature
   return the systemAppearance
end __popoverSignature

/**
Marks a group of tools in the popover as out of date, so that it is built
again the next time it is opened. With no parameter, all of them.

Sent by the toolbar when extensions are installed, removed, or shown or
hidden in the tools, so that the Widgets group always matches.
*/
command revIDEDockPopoverInvalidate pGroup
   local tStack
   if pGroup is empty then
      put empty into sPopoverBuiltA
   else
      repeat for each line tStack in __popoverStacks()
         delete variable sPopoverBuiltA[tStack][pGroup]
      end repeat
   end if
end revIDEDockPopoverInvalidate

# The popover's stack script. Scrolling is handled here and not in the cells
# or the list, so that it works wherever the mouse is in the popover: the
# controls under the mouse just let the messages through. scrollWheel is
# sent on macOS and Windows; where it is not, the wheel arrives as a raw key.
private function __popoverStackScript
   return "on closeStack" & return & \
         "   revIDEDockPopoverClosed" & return & \
         "end closeStack" & return & return & \
         "on scrollWheel pDeltaX, pDeltaY" & return & \
         "   if pDeltaY is 0 then pass scrollWheel" & return & \
         "   if pDeltaY < 0 then" & return & \
         "      revIDEDockPopoverScroll the long id of me, 65308" & return & \
         "   else" & return & \
         "      revIDEDockPopoverScroll the long id of me, 65309" & return & \
         "   end if" & return & \
         "end scrollWheel" & return & return & \
         "on rawKeyDown pKey" & return & \
         "   revIDEDockPopoverScroll the long id of me, pKey" & return & \
         "   if the result is not true then pass rawKeyDown" & return & \
         "end rawKeyDown" & return
end __popoverStackScript

private function __popoverItemsScript
   return "on mouseUp" & return & \
         "   local tCell" & return & \
         "   put the long id of the target into tCell" & return & \
         "   repeat while word 1 of tCell is not among the items of" && quote & "card,stack" & quote & return & \
         "      if the cDockKind of tCell is not empty then" & return & \
         "         revIDEDockToolPicked tCell" & return & \
         "         exit mouseUp" & return & \
         "      end if" & return & \
         "      put the long owner of tCell into tCell" & return & \
         "   end repeat" & return & \
         "end mouseUp" & return & return & \
         "on mouseDown" & return & \
         "   local tCell" & return & \
         "   put the long id of the target into tCell" & return & \
         "   repeat while word 1 of tCell is not among the items of" && quote & "card,stack" & quote & return & \
         "      if the cDockKind of tCell is not empty then" & return & \
         "         revIDEDockToolPressed tCell" & return & \
         "         exit mouseDown" & return & \
         "      end if" & return & \
         "      put the long owner of tCell into tCell" & return & \
         "   end repeat" & return & \
         "end mouseDown" & return
end __popoverItemsScript

/**
Sent by the popover to scroll the list of tools it is showing.

pStack: the long id of the popover stack
pKey: the raw key of the scroll wheel, 65308 or 65309

The result is true if the key was a scroll.
*/
command revIDEDockPopoverScroll pStack, pKey
   local tStep, tList
   switch pKey
      case 65309
         put - kPopoverScrollStep into tStep
         break
      case 65308
         put kPopoverScrollStep into tStep
         break
      default
         return false
   end switch
   put "items_" & the cDockGroup of pStack into tList
   if there is a group tList of pStack and the vScrollbar of group tList of pStack then
      set the vScroll of group tList of pStack to \
            max(0, the vScroll of group tList of pStack + tStep)
   end if
   return true
end revIDEDockPopoverScroll

/**
Sent when a tool is clicked in the popover.

pCell: the long id of the cell that was clicked
*/
command revIDEDockToolPicked pCell
   local tKind, tTypeID, tToolName, tStyle, tName, tTools
   put the cDockKind of pCell into tKind
   put the cDockTypeID of pCell into tTypeID
   put the cDockToolName of pCell into tToolName
   put the cDockStyle of pCell into tStyle
   put the cDockName of pCell into tName
   put __toolsScriptStack() into tTools

   if sDraggedOut is true then
      # The end of a drag out of the popover, not a click.
      put false into sDraggedOut
      exit revIDEDockToolPicked
   end if

   if tKind is "option" and tToolName ends with "line size tool" then
      # A menu, popped up over the popover, which goes when a size is
      # chosen: the engine pops a menu up only with the mouse over one
      # of its windows, and with the popover gone it might be over none.
      __popupLineSizeMenu tToolName
      exit revIDEDockToolPicked
   end if

   __closePopover

   switch tKind
      case "tool"
         revIDESetTool tToolName
         break
      case "option"
         __runToolOption tToolName, pCell
         break
      case "graphic tool"
         # The Tools palette holds the line and fill settings for drawing.
         dispatch "revToolsConfigureTemplateGraphic" to stack tTools with tStyle, tName
         revIDESetTool "graphic tool"
         break
      case "paint tool"
         dispatch "revToolsConfigurePaint" to stack tTools
         revIDESetTool tToolName
         # Painting needs colours. The Tools palette clears them when
         # none has been chosen in it, so fall back to black: a brush
         # that paints white on a new image looks as if it does nothing.
         if the penColor is empty then set the penColor to "0,0,0"
         if the brushColor is empty then set the brushColor to "0,0,0"
         # The tool only works once its cursor has been set like this.
         switch tToolName
            case "spray tool"
               set the spray to the spray
               break
            case "eraser tool"
               set the eraser to the eraser
               break
            case "brush tool"
               set the brush to the brush
               break
         end switch
         break
      default
         __createObject tTypeID
         break
   end switch

   # Opening the popover gave the toolbar the keyboard focus. Hand it back
   # to the stack being edited.
   if the mode of the topStack is 1 then
      go stack (the short name of the topStack)
   end if
   revIDEDockToolbarRefresh
end revIDEDockToolPicked

# Runs one of the Tools palette's paint settings (a colour or the brush
# shape) for a cell in the popover.
#
# The Tools palette keeps these settings in its own script and offers them
# through revToolsOptionClicked, which reads the setting's name from the
# object the message was sent to. So the palette stack itself is given the
# name for the moment, and the message is sent to it. That works with the
# palette closed.
private command __runToolOption pToolName, pCell
   local tTools, tOldDefault, tIcon, tGroup
   put __toolsScriptStack() into tTools
   if there is an image "icon" of pCell then
      put the long id of image "icon" of pCell into tIcon
   else
      put pCell into tIcon
   end if
   
   put the defaultStack into tOldDefault
   set the defaultStack to tTools
   set the cToolName of stack tTools to pToolName
   dispatch "revToolsOptionClicked" to stack tTools with 1, tIcon
   set the cToolName of stack tTools to empty
   set the defaultStack to tOldDefault
   __refreshPaintTool
   
   # Remember a colour so that the popover can show it next time.
   if pToolName ends with "color tool" and the colorOverlay["color"] of tIcon is not empty then
      put the cDockGroup of stack __popoverStack() into tGroup
      put the colorOverlay["color"] of tIcon into sOptionColorsA[tGroup][pToolName]
   end if
end __runToolOption


# The line size is chosen from a menu. The Tools palette pops that menu up
# from a button of its own, which it cannot do while it is closed, as it is
# here. So the menu is popped up from a hidden button in the toolbar's
# stack, and the choice is handed to the palette's script (see
# revIDEDockLineSizePicked), which is where the setting is kept.
private command __popupLineSizeMenu pToolName
   local tMenuBar, tButton, tText, tCurrent, tLine, tOldDefault, tCantModify
   put revIDEPaletteToStackName("menubar") into tMenuBar
   put "None,1,2,3,4,6,8,10,-,Other..." into tText
   replace comma with return in tText

   # Tick the size in force.
   put sLineSizesA[pToolName] into tCurrent
   if tCurrent is empty then put 1 into tCurrent
   if tCurrent is 0 then put "None" into tCurrent
   set the wholeMatches to true
   put lineOffset(tCurrent, tText) into tLine
   set the wholeMatches to false
   if tLine is 0 then put the number of lines of tText into tLine
   put "!c" before line tLine of tText

   __lockMessages
   if there is not a button kLineSizeMenu of stack tMenuBar then
      # The toolbar's stack cannot be modified, as a rule.
      put the cantModify of stack tMenuBar into tCantModify
      set the cantModify of stack tMenuBar to false
      put the defaultStack into tOldDefault
      set the defaultStack to tMenuBar
      reset the templateButton
      set the style of the templateButton to "menu"
      set the menuMode of the templateButton to "popup"
      set the visible of the templateButton to false
      create button kLineSizeMenu
      reset the templateButton
      set the defaultStack to tOldDefault
      set the cantModify of stack tMenuBar to tCantModify
      set the rect of button kLineSizeMenu of stack tMenuBar to -10,-10,-5,-5
      set the script of button kLineSizeMenu of stack tMenuBar to \
            "on menuPick pWhich" & return & \
            "   revIDEDockLineSizePicked the cDockToolName of me, pWhich" & return & \
            "end menuPick"
   end if
   put the long id of button kLineSizeMenu of stack tMenuBar into tButton
   set the cDockToolName of tButton to pToolName
   set the text of tButton to tText
   __unlockMessages

   popup tButton
end __popupLineSizeMenu

/**
Sent by the line size menu of the Vectors and Paint groups.

pToolName: "graphic line size tool" or "paint line size tool"
pWhich: the menu item chosen
*/
command revIDEDockLineSizePicked pToolName, pWhich
   local tTools, tOldDefault, tCurrent
   __closePopover
   if pWhich is "Other..." then
      put sLineSizesA[pToolName] into tCurrent
      if tCurrent is empty then put 1 into tCurrent
      ask "Please enter a line size:" with tCurrent titled "Line Size"
      if it is empty or the result is "Cancel" then exit revIDEDockLineSizePicked
      put it into pWhich
   end if
   if pWhich is "None" then put 0 into pWhich
   if pWhich is not a number or pWhich < 0 then exit revIDEDockLineSizePicked
   put pWhich into sLineSizesA[pToolName]

   # The palette's script takes the choice from a menu button of its own.
   put __toolsScriptStack() into tTools
   __lockMessages
   if there is not a button "lineSizeMenu" of stack tTools then
      put the defaultStack into tOldDefault
      set the defaultStack to tTools
      reset the templateButton
      set the visible of the templateButton to false
      create button "lineSizeMenu"
      reset the templateButton
      set the defaultStack to tOldDefault
   end if
   set the cName of button "lineSizeMenu" of stack tTools to pToolName
   __unlockMessages
   dispatch "menuPick" to button "lineSizeMenu" of stack tTools with pWhich

   if pToolName begins with "graphic" then
      dispatch "revToolsConfigureTemplateGraphicProperties" to stack tTools
   else
      dispatch "revToolsConfigurePaint" to stack tTools
      __refreshPaintTool
   end if
end revIDEDockLineSizePicked

# The brush, spray can and eraser paint with a shape that the engine builds
# when the shape is set, in the colour current at that moment. A colour
# chosen afterwards is not picked up until the shape is set again, so set it
# to itself. (This is why choosing a brush pattern made a new colour appear.)
private command __refreshPaintTool
   switch the tool
      case "brush tool"
         set the brush to the brush
         break
      case "spray tool"
         set the spray to the spray
         break
      case "eraser tool"
         set the eraser to the eraser
         break
   end switch
end __refreshPaintTool

# Where on a card to put a new object: the middle, unless an object is
# already centred there, in which case a step down and to the right of it,
# and so on. Without this a second object of the same kind lands exactly on
# top of the first and looks as if it was never made.
constant kNewObjectStep = 16

private function __newObjectLoc pCard
   local tCentre, tLoc, tTaken, tControl, tControlLoc
   put the loc of pCard into tCentre
   put tCentre into tLoc
   repeat forever
      put false into tTaken
      repeat with tControl = 1 to the number of controls of pCard
         put the loc of control tControl of pCard into tControlLoc
         if abs(item 1 of tControlLoc - item 1 of tLoc) <= 1 \
               and abs(item 2 of tControlLoc - item 2 of tLoc) <= 1 then
            put true into tTaken
            exit repeat
         end if
      end repeat
      if not tTaken then return tLoc
      add kNewObjectStep to item 1 of tLoc
      add kNewObjectStep to item 2 of tLoc
      # Run out of card: the middle will have to do.
      if item 1 of tLoc > the width of pCard - kNewObjectStep \
            or item 2 of tLoc > the height of pCard - kNewObjectStep then
         return tCentre
      end if
   end repeat
end __newObjectLoc

/**
Sent when the mouse goes down on a tool in the popover. A control or widget
can be dragged out of the popover and dropped where it is wanted, as it can
be out of the Tools palette; a click (see revIDEDockToolPicked) puts it in
the middle of the card.

pCell: the long id of the cell the mouse went down on
*/
command revIDEDockToolPressed pCell
   local tStart, tNow, tTypeID
   put false into sDraggedOut
   if the cDockKind of pCell is not "create" then exit revIDEDockToolPressed

   # A drag starts once the mouse has moved a little with the button down.
   put the screenMouseLoc into tStart
   repeat
      if the mouse is up then exit revIDEDockToolPressed
      put the screenMouseLoc into tNow
      if abs(item 1 of tNow - item 1 of tStart) >= kDragThreshold \
            or abs(item 2 of tNow - item 2 of tStart) >= kDragThreshold then
         exit repeat
      end if
      wait for 10 milliseconds
   end repeat

   put the cDockTypeID of pCell into tTypeID
   put true into sDraggedOut
   # On Linux the popover stays open until the button is let go. It is the
   # window that took the press, and under Wayland the engine sees the mouse
   # as up, and stops following it, once that window has gone.
   if the platform is not "linux" then
      __closePopover
   end if
   __dragOut tTypeID
end revIDEDockToolPressed

# Follows the mouse with a picture of the control until the button is let
# go, then makes the control there if that is over a stack that can be
# edited. This is how the Tools palette does it (its mouseDown handler), and
# the stack that carries the picture has the same name as the palette's.
private command __dragOut pTypeID
   local tOldDefault, tControl, tError, tStack, tStacks, tLoc, tRect, tObject

   put the defaultStack into tOldDefault
   reset the templateGraphic
   if the tool is not "browse tool" and the tool is not "pointer tool" then
      choose pointer tool
   end if

   try
      # The picture: a stack the shape of the control.
      lock screen
      __lockMessages
      if there is a stack kDragStack then delete stack kDragStack
      reset the templateStack
      set the name of the templateStack to kDragStack
      set the visible of the templateStack to false
      if the systemAppearance is "dark" then
         set the backgroundColor of the templateStack to "45,45,45"
      else
         set the backgroundColor of the templateStack to the hiliteColor
      end if
      set the decorations of the templateStack to "noShadow"
      set the blendLevel of the templateStack to 25
      set the loc of the templateStack to -500,-500
      create invisible stack
      reset the templateStack
      set the defaultStack to kDragStack

      revIDECreateObject pTypeID, the long id of card 1 of stack kDragStack, "0,0"
      put the result into tControl
      if tControl is false or tControl is empty then
         throw "no control"
      end if
      set the width of stack kDragStack to the width of tControl
      set the height of stack kDragStack to the height of tControl
      set the topLeft of tControl to 0,0
      if word 1 of tControl is "widget" then
         set the foregroundColor of tControl to __iconColor()
      end if
      # A data grid is shown as it is: a snapshot of one comes out empty.
      if pTypeID is not "com.livecode.interface.classic.datagrid" then
         set the visible of the templateImage to false
         import snapshot from rect (the rect of tControl) of tControl
         reset the templateImage
         set the windowShape of stack kDragStack to the id of image 1 of stack kDragStack
         set the rect of stack kDragStack to the rect of image 1 of stack kDragStack
      end if
      __unlockMessages
      unlock screen
      # Closing the popover from its own mouseDown leaves the screen locked
      # until that handler ends, and on Windows a window with a shape only
      # moves when the screen is redrawn: the picture would stay where it
      # was made.
      repeat while the lockScreen
         unlock screen
      end repeat

      set the loc of stack kDragStack to the screenMouseLoc
      show stack kDragStack
      revIDESetCursor "com.livecode.cursor.grabclose"

      repeat while the mouse is down
         # Lets the engine see the mouse move.
         wait for 0
         set the loc of stack kDragStack to the screenMouseLoc
      end repeat
      put the screenMouseLoc into tLoc
   catch tError
      __unlockMessages
      unlock screen
   end try

   revIDEResetCursor
   __closePopover
   __lockMessages
   if there is a stack kDragStack then delete stack kDragStack
   __unlockMessages
   set the defaultStack to tOldDefault
   if tLoc is empty then exit __dragOut

   # The stack it was dropped on: the frontmost one under the mouse that
   # can be edited.
   put revIDEEditableStacks() into tStacks
   repeat for each line tStack in tStacks
      if tStack is kDragStack or tStack begins with "revDataViewControl" then next repeat
      if revIDEStackNameIsIDEStack(tStack) or the cantModify of stack tStack then next repeat
      put the rect of stack tStack into tRect
      if tLoc is not within tRect then next repeat

      set the defaultStack to tStack
      revIDECreateObject pTypeID, the long id of stack tStack, \
            (item 1 of tLoc - item 1 of tRect) & comma & (item 2 of tLoc - item 2 of tRect)
      put the result into tObject
      set the defaultStack to tOldDefault
      choose pointer tool
      if tObject is not false and tObject is not empty then
         select tObject
      end if
      exit repeat
   end repeat
   revIDEDockToolbarRefresh
end __dragOut

# Adds a new object of the given type to the middle of the stack being
# edited and selects it, as a double-click in the Tools palette does.
private command __createObject pTypeID
   if the mode of the topStack is not 1 or the cantModify of the topStack then
      beep
      exit __createObject
   end if

   local tObject
   lock screen
   revIDECreateObject pTypeID, the long id of the topStack, __newObjectLoc(the long id of this card of the topStack)
   put the result into tObject
   choose pointer tool
   if tObject is not false and tObject is not empty then
      select tObject
   end if
   unlock screen
end __createObject
