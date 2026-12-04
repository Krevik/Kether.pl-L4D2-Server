Srcds (init.d and systemd) services – choose the most suitable for you:
  /etc:       system-mode
  ~/.config:  user-mode (secure, but requires a clean user logon (not through "su"), or a user setup script (setting missing env vars), 
			see: https://unix.stackexchange.com/questions/641127/starting-a-systemd-user-instance-for-a-user-from-a-shell
			example in one command: 
			`XDG_RUNTIME_DIR="/run/user/$(id -u)" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus" systemd-run --user --wait --collect systemctl --user start l4d2-srcds1.service`

			user's lingering must be enabled as well:
			https://wiki.archlinux.org/title/systemd/User#Automatic_start-up_of_systemd_user_instances
			`sudo loginctl enable-linger steam`)
