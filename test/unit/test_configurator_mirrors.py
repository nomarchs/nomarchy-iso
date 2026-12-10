"""The package mirrors the configurator hands archinstall for the installed
system."""

import json
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class ConfiguratorMirrorsTest(unittest.TestCase):
    # The configurator pastes these lines into its user_configuration.json
    # heredocs; a stray backslash there makes the installer die on
    # "Invalid \\escape" before it touches the disk.
    def test_mirror_lines_are_valid_json_in_the_heredoc(self):
        configurator = (ROOT / "configs/airootfs/root/configurator").read_text()
        servers = re.search(r"^archinstall_custom_servers='.*?'$", configurator, re.M | re.S)
        self.assertIsNotNone(servers)
        script = (servers.group()
                  + '\ncat <<-_EOF_\n{"custom_servers": [\n$archinstall_custom_servers\n]}\n_EOF_\n')
        result = subprocess.run(["bash", "-c", script], check=True, capture_output=True, text=True)
        urls = [server["url"] for server in json.loads(result.stdout)["custom_servers"]]
        self.assertEqual(urls[0], "https://geo.mirror.pkgbuild.com/$repo/os/$arch")
        self.assertTrue(all(url.endswith("/$repo/os/$arch") for url in urls), urls)


if __name__ == "__main__":
    unittest.main()
