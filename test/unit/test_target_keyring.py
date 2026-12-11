"""The target's pacman keyring: which keyrings the installer populates, and
when the unit that populates them runs.

The install runs offline with SigLevel = Never, so a target keyring missing a
distribution key looks fine until its first online pacman run fails with
"unknown trust".
"""

import sys
import types
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "configs/airootfs/usr/share/nomarchy-iso"))
sys.modules.setdefault(
    "orchestrator.archinstall_adapter",
    types.ModuleType("orchestrator.archinstall_adapter"),
)
from orchestrator import phases_impl  # noqa: E402


class TargetKeyringTest(unittest.TestCase):
    # The root image ships no keyring; the installer populates the target's
    # from the keyring packages the image holds.
    def script(self):
        ctx = mock.Mock()
        ctx.target = Path("/mnt")
        ctx.state = {}
        with mock.patch.object(phases_impl.subprocess, "run"), \
                mock.patch.object(phases_impl.subprocess, "Popen") as popen, \
                mock.patch.object(phases_impl, "info", lambda _message: None):
            phases_impl._start_target_keyring_init(ctx)
        return popen.call_args.args[0][-1]

    def test_arch_and_nomarchy_keys_are_trusted_and_nothing_else(self):
        self.assertTrue(self.script().endswith(" --populate archlinux nomarchy"), self.script())


class KeyringBeforeSystemFinalizerTest(unittest.TestCase):
    # The keyring unit keeps running while nomarchy-apply-system runs;
    # create_factory_snapshot joins it.
    def test_the_keyring_unit_keeps_running_alongside(self):
        ctx = mock.Mock()
        ctx.defer_provisioning = False
        ctx.username = "nomarchy"
        ctx.target = Path("/mnt")
        proc = mock.Mock(returncode=0)
        proc.communicate.return_value = ("", None)
        ctx.state = {"target_keyring_proc": proc}
        seen = []
        with mock.patch.object(phases_impl, "_mask_mkinitcpio_pacman_hooks"), \
                mock.patch.object(phases_impl, "_unmask_mkinitcpio_pacman_hooks"), \
                mock.patch.object(phases_impl, "_run_target_setup_command",
                                  lambda ctx, cmd: seen.append("target_keyring_proc" in ctx.state)):
            phases_impl.run_system_finalizer(ctx)
        self.assertEqual(seen, [True])


if __name__ == "__main__":
    unittest.main()
