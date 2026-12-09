"""Derive a non-personal marker after the existing signing checks.
Never return, log or persist device identifiers. This does not authenticate
an arbitrary plist: the existing security cms/codesign pipeline does that.
"""

MARKER_KEY = "BikeXerciseBetaChannel"
AD_HOC = "adhoc-v1"
NONE = "none"
EXPECTED_BUNDLE = "de.p1337.LoRaLab"


def marker_for_profile(profile):
    if not isinstance(profile, dict):
        return NONE
    ent = profile.get("Entitlements")
    devices = profile.get("ProvisionedDevices")
    prefixes = profile.get("ApplicationIdentifierPrefix")
    if not isinstance(ent, dict) or ent.get("get-task-allow") is not False:
        return NONE
    if profile.get("ProvisionsAllDevices", False) is not False:
        return NONE
    if ent.get("beta-reports-active", False) is not False:
        return NONE
    if not isinstance(devices, list) or not devices or not all(isinstance(d, str) and d.strip() for d in devices):
        return NONE
    if not isinstance(prefixes, list) or not prefixes or not isinstance(prefixes[0], str) or not prefixes[0]:
        return NONE
    if ent.get("application-identifier") != f"{prefixes[0]}.{EXPECTED_BUNDLE}":
        return NONE
    return AD_HOC


def verify_export_marker(profile, signed_entitlements, info, expected):
    """Called only after existing UUID/team/identity/entitlements verification."""
    if not isinstance(info, dict) or not isinstance(signed_entitlements, dict):
        raise ValueError("Invalid signed beta channel evidence")
    if expected not in (NONE, AD_HOC) or marker_for_profile(profile) != expected or info.get(MARKER_KEY) != expected:
        raise ValueError("Signed beta channel marker mismatch")
    if expected == AD_HOC:
        if signed_entitlements.get("get-task-allow", False) is not False:
            raise ValueError("Debuggable app cannot carry beta marker")
        if signed_entitlements.get("application-identifier") != profile["Entitlements"]["application-identifier"]:
            raise ValueError("Beta app identifier mismatch")
    return expected
