# Stands in for Nomarchy's install/provisioning/progress-icon.sh, which
# build-iso.sh vendors into the ISO from the runtime package, so dashboard tests
# run without an Nomarchy runtime. They cover the dashboard around the progress
# screen; the screen itself is tested where it lives, in the nomarchy repo.
progress_icon_layout() { :; }
progress_icon_static() { :; }
progress_icon_frame() { :; }
progress_icon_finish() { :; }
