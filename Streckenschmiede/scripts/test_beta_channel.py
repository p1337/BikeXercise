import unittest
from copy import deepcopy
from beta_channel import AD_HOC, NONE, MARKER_KEY, marker_for_profile, verify_export_marker

BASE = {"Entitlements":{"get-task-allow":False,"application-identifier":"TESTPREFIX.de.p1337.LoRaLab"},"ApplicationIdentifierPrefix":["TESTPREFIX"],"ProvisionedDevices":["synthetic-device-not-a-real-identifier"]}

class BetaChannelTest(unittest.TestCase):
    def test_positive(self):
        self.assertEqual(marker_for_profile(BASE), AD_HOC)
        self.assertEqual(verify_export_marker(BASE,BASE["Entitlements"],{MARKER_KEY:AD_HOC},AD_HOC),AD_HOC)
    def test_ineligible(self):
        for field,value in [("ProvisionedDevices",[]),("ProvisionedDevices",None),("ProvisionedDevices","test"),("ProvisionedDevices",[""]),("ProvisionedDevices",[1]),("ProvisionsAllDevices",True),("ProvisionsAllDevices",1),("ApplicationIdentifierPrefix",[]),("ApplicationIdentifierPrefix",[None]),("Entitlements",None)]:
            with self.subTest(field=field,value=value):
                profile=deepcopy(BASE); profile[field]=value
                self.assertEqual(marker_for_profile(profile), NONE)
        for field,value in [("get-task-allow",True),("get-task-allow",None),("get-task-allow",0),("beta-reports-active",True),("application-identifier","TESTPREFIX.other.app")]:
            with self.subTest(field=field,value=value):
                profile=deepcopy(BASE); profile["Entitlements"][field]=value
                self.assertEqual(marker_for_profile(profile), NONE)
        profile=deepcopy(BASE); del profile["ProvisionedDevices"]
        self.assertEqual(marker_for_profile(profile), NONE)
        profile=deepcopy(BASE); del profile["Entitlements"]["get-task-allow"]
        self.assertEqual(marker_for_profile(profile), NONE)
        self.assertEqual(marker_for_profile(None),NONE)
    def test_export_mismatch(self):
        for marker in [None,"none","adhoc-v1 ",True]:
            with self.subTest(marker=marker):
                with self.assertRaises(ValueError):
                    verify_export_marker(BASE,BASE["Entitlements"],{MARKER_KEY:marker},AD_HOC)
        for ent in [{"get-task-allow":True,"application-identifier":BASE["Entitlements"]["application-identifier"]},{"get-task-allow":False,"application-identifier":"TESTPREFIX.other.app"},None]:
            with self.subTest(ent=ent):
                with self.assertRaises(ValueError):
                    verify_export_marker(BASE,ent,{MARKER_KEY:AD_HOC},AD_HOC)
        profile=deepcopy(BASE); profile["ProvisionsAllDevices"]=True
        with self.assertRaises(ValueError):
            verify_export_marker(profile,BASE["Entitlements"],{MARKER_KEY:AD_HOC},AD_HOC)
        self.assertEqual(verify_export_marker(profile,BASE["Entitlements"],{MARKER_KEY:NONE},NONE),NONE)
        with self.assertRaises(ValueError):
            verify_export_marker(BASE,BASE["Entitlements"],{MARKER_KEY:NONE},NONE)

if __name__ == "__main__": unittest.main(verbosity=2)
