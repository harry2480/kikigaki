on run
	tell application "System Events"
		repeat 60 times
			if exists process "Kikigaki" then
				if (count of menu bars of process "Kikigaki") > 0 then exit repeat
			end if
			delay 0.5
		end repeat
		-- 遅れて窓が開かないことも確かめる
		delay 2

		tell process "Kikigaki"
			if (count of windows) > 0 then error "専用の窓が開いています"
			log "メニューバーの数: " & (count of menu bars)
			set statusItem to menu bar item 1 of last menu bar
			log "項目: " & (description of statusItem)

			ignoring application responses
				click statusItem
			end ignoring
			delay 1
			set itemNames to name of menu items of menu 1 of statusItem
			log itemNames
			if itemNames does not contain "停止中" then error "録音の状態が出ていません"
			if itemNames does not contain "Kikigakiを終了" then error "終了の操作が出ていません"
			-- 押すとアプリが終わり、返事が来ないことがある。終わったかは呼び出し元で確かめる
			try
				click menu item "Kikigakiを終了" of menu 1 of statusItem
			on error message
				log message
			end try
		end tell
	end tell
end run
