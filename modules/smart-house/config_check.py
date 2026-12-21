"""Run Home Assistant's check_config and fail on any logged error.

Usage: python config_check.py -c CONFIG_DIR --fail-on-warnings
"""

import logging
import sys

from homeassistant import core_config
from homeassistant.scripts import check_config

# Like the service's `hass --skip-pip`. Otherwise HA wants exact versions of
# requirements of integrations that aren't packaged.
init = core_config.Config.__init__


def skip_pip_init(self, *args, **kwargs):
    init(self, *args, **kwargs)
    self.skip_pip = True


core_config.Config.__init__ = skip_pip_init


# check_config passes an invalid automation or script. HA only logs it and
# disables it. Device triggers are logged too, because the check has no
# device registry. Those are expected.
class Errors(logging.Handler):
    def __init__(self):
        super().__init__(logging.ERROR)
        self.records = []

    def emit(self, record):
        if "Unknown device" not in record.getMessage():
            self.records.append(record)


errors = Errors()
logging.getLogger().addHandler(errors)

status = check_config.run(sys.argv[1:])
if errors.records:
    print(f"{len(errors.records)} error(s) logged:")
    for record in errors.records:
        print(f"  - {record.getMessage()}")
    status = status or 1
sys.exit(status)
