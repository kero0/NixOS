{ config, lib, ... }:
{
  home = {
    file = {
      ".hammerspoon/init.lua".text = ''
        local lastCmdQ = 0
        local interval = 1.5

        local function quit()
            local elapsed = hs.timer.secondsSinceEpoch() - lastCmdQ
            lastCmdQ = hs.timer.secondsSinceEpoch()
            if elapsed < interval then
                local res = hs.application.frontmostApplication():selectMenuItem("^Quit.*$")
            else
              hs.alert("Press ⌘+q again to quit",interval)
            end
        end

        cmdQ = hs.hotkey.bind({"cmd"},"q", quit)
      ''
      + lib.optionalString config.my.keyboard.enable ''

        -- Tap Control (including Caps Lock mapped to Control) for Escape
        local ctrlPressedAt = nil
        local ctrlUsedWithOther = false
        local ctrlTapTimeout = 0.25

        ctrlTapFlags = hs.eventtap.new({ hs.eventtap.event.types.flagsChanged }, function(evt)
            local flags = evt:getFlags()
            local onlyCtrl = flags.ctrl and not (flags.cmd or flags.alt or flags.shift or flags.fn)
            if onlyCtrl then
                if not ctrlPressedAt then
                    ctrlPressedAt = hs.timer.secondsSinceEpoch()
                    ctrlUsedWithOther = false
                end
            elseif ctrlPressedAt then
                local elapsed = hs.timer.secondsSinceEpoch() - ctrlPressedAt
                local sendEsc = (not flags.ctrl) and (not ctrlUsedWithOther) and (elapsed < ctrlTapTimeout)
                ctrlPressedAt = nil
                ctrlUsedWithOther = false
                if sendEsc then
                    hs.eventtap.keyStroke({}, "escape", 0)
                end
            end
            return false
        end)

        ctrlTapKeys = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function()
            if ctrlPressedAt then
                ctrlUsedWithOther = true
            end
            return false
        end)

        ctrlTapFlags:start()
        ctrlTapKeys:start()
      '';
    };
  };
}
