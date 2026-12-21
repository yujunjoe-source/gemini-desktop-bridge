import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

os.environ["PYTHONDONTWRITEBYTECODE"]="1"
import bridge

class BridgeTests(unittest.TestCase):
    def setUp(self):
        self.d=tempfile.TemporaryDirectory()
        bridge.ROOT=Path(self.d.name)
    def tearDown(self): self.d.cleanup()
    def test_dedup_cancel(self):
        j=bridge.submit("research this",kind="research",request_id="one")
        self.assertEqual(j["state"],"queued")
        self.assertEqual(bridge.submit("research this",kind="research",request_id="one")["job_id"],j["job_id"])
        with self.assertRaises(ValueError): bridge.submit("other",request_id="one")
        self.assertEqual(bridge.cancel(j["job_id"])["state"],"cancelled")
        self.assertIsNone(bridge.claim())
    def test_success_artifact(self):
        j=bridge.submit("create report",expected_artifacts=["report.md"])
        i=j["job_id"]; claimed=bridge.claim()
        p=Path(j["artifact_dir"])/"report.md"
        p.write_text("Report")
        def fake(op,marker,prompt=None,*args):
            if op=="submit":
                self.assertTrue(prompt.startswith(marker))
                return {"ok":True}
            return {"matched":True,"running":False,"response_present":True,"done_marker":True,"response":"BRIDGE_DONE_"+i}
        done=bridge.execute(claimed,native=fake,sleep=lambda n:None)
        self.assertEqual(done["state"],"completed")
        data=bridge.result(i)
        self.assertEqual(data["artifacts"][0]["name"],"report.md")
        self.assertTrue(data["response"].startswith("BRIDGE_DONE"))
    def test_missing_artifact(self):
        j=bridge.submit("create video",kind="video",expected_artifacts=["video.mp4"])
        def fake(op,marker,prompt=None,*args):
            return {"matched":True,"running":False,"response_present":True,"done_marker":True,"video_present":True,"response":"done"}
        self.assertEqual(bridge.execute(bridge.claim(),native=fake)["state"],"needs_review")
    def test_ambiguous_submission_not_requeued(self):
        j=bridge.submit("test"); calls=[]
        def fake(op,*args):
            calls.append(op); raise RuntimeError("uncertain")
        self.assertEqual(bridge.execute(bridge.claim(),native=fake)["state"],"needs_review")
        self.assertEqual(calls,["submit"]); self.assertIsNone(bridge.claim())
    def test_wrong_conversation_no_cancel(self):
        j=bridge.submit("test")
        def fake(op,*args):
            if op=="submit": return {"ok":True}
            return {"matched":False,"running":True}
        self.assertEqual(bridge.execute(bridge.claim(),native=fake)["state"],"needs_review")
    def test_reject_bad_paths(self):
        with self.assertRaises(ValueError): bridge.submit("x",expected_artifacts=["../secret"])
        with self.assertRaises(ValueError): bridge.status("../secret")
    def test_mode_routing(self):
        self.assertEqual(bridge.submit("clip",kind="video")["mode"],"standard")
        self.assertEqual(bridge.submit("pic",kind="image")["mode"],"standard")
        self.assertEqual(bridge.submit("deep",kind="deep_research")["mode"],"standard")
        self.assertEqual(bridge.submit("review",kind="code_review")["mode"],"task")
        self.assertEqual(bridge.submit("pic",kind="image",mode="task")["mode"],"task")
        self.assertEqual(bridge.submit("review",kind="code_review",folder="Documents")["folder"],"Documents")
        with self.assertRaises(ValueError): bridge.submit("pic",kind="image",mode="standard",folder="Documents")
        with self.assertRaises(ValueError): bridge.submit("review",kind="code_review",folder="../etc")
        with self.assertRaises(ValueError): bridge.submit("clip",kind="video",mode="task")
        with self.assertRaises(ValueError): bridge.submit("deep",kind="deep_research",mode="task")
        self.assertIn("deep_research",bridge.health()["capabilities"]["standard_only_kinds"])
    def test_image_auto_export(self):
        j=bridge.submit("pic",kind="image",expected_artifacts=["test.png"])
        def fake(op,*args):
            return {"matched":True,"running":False,"response_present":True,"image_present":True}
        calls=[]
        def exporter(job):
            calls.append(job["job_id"])
            if len(calls)==1: raise RuntimeError("No image copied.")
            (Path(job["artifact_dir"])/"test.png").write_bytes(b"fake PNG fixture")
        done=bridge.execute(bridge.claim(),native=fake,sleep=lambda n:None,exporter=exporter)
        self.assertEqual(done["state"],"completed")
        self.assertEqual(calls,[j["job_id"],j["job_id"]])
    def test_deep_research_auto_confirm_and_sandbox_fail(self):
        j=bridge.submit("deep topic",kind="deep_research")
        step={"n":0}; confirmed=[]
        def fake(op,marker,*args):
            if op=="submit": return {"ok":True}
            if op=="confirm_plan": confirmed.append(marker); return {"ok":True,"confirmed":True}
            step["n"]+=1
            if step["n"]==1:
                return {"matched":True,"running":False,"response_present":True,"plan_confirm_present":True,"done_marker":False,"response":"plan"}
            return {"matched":True,"running":False,"response_present":True,"plan_confirm_present":True,"canvas_present":True,"canvas_report":"A"*600,"done_marker":False,"response":"done"}
        done=bridge.execute(bridge.claim(),native=fake,sleep=lambda n:None)
        self.assertEqual(done["state"],"completed")
        self.assertEqual(len(confirmed),1)
        j2=bridge.submit("read pdf",kind="pdf_analysis")
        def fake_sandbox(op,marker,*args):
            if op=="submit": return {"ok":True}
            return {"matched":True,"running":False,"response_present":True,"done_marker":False,"response":"Access denied by sandbox"}
        done2=bridge.execute(bridge.claim(),native=fake_sandbox,sleep=lambda n:None)
        self.assertEqual(done2["state"],"failed")
        (bridge.ROOT/"paused.json").write_text("{}")
        self.assertTrue(bridge.resume()["was_paused"])
        self.assertFalse((bridge.ROOT/"paused.json").exists())
    def test_readonly_attachments_and_repo_bundle(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root/"a.py").write_text("x = 1\ny = 2\n", encoding="utf-8")
            (root/"b.txt").write_text("hello\n", encoding="utf-8")
            j = bridge.submit("review repo", kind="code_review", input_dir=str(root))
            self.assertEqual(j["mode"], "standard")
            job_rec = bridge.read(j["job_id"])
            full_prompt = bridge.build_prompt(job_rec)
            self.assertIn("=== FILE: a.py (2 lines) ===", full_prompt)
            self.assertIn("1: x = 1", full_prompt)
            j2 = bridge.submit("read file", kind="pdf_analysis", input_files=[str(root/"b.txt")])
            self.assertEqual(j2["mode"], "standard")
            self.assertIn("1: hello", bridge.build_prompt(bridge.read(j2["job_id"])))
            with self.assertRaises(ValueError):
                bridge.submit("bad", input_dir=str(Path.home()))
            with self.assertRaises(ValueError):
                bridge.submit("bad", input_dir=str(bridge.ROOT))
    def test_quota_exceeded_and_account_label_resume(self):
        j = bridge.submit("analyze topic", kind="research")
        def fake_quota(op, marker, *args):
            if op == "submit": return {"ok": True}
            return {"matched": True, "running": False, "response_present": True, "done_marker": False, "response": "You've reached your limit for now. Upgrade to continue."}
        done = bridge.execute(bridge.claim(), native=fake_quota, sleep=lambda n: None)
        self.assertEqual(done["state"], "quota_exceeded")
        (bridge.ROOT / "paused.json").write_text('{"reason":"quota_exceeded"}')
        res = bridge.resume(account_label="acct-2")
        self.assertTrue(res["was_paused"])
        self.assertEqual(res["account_label"], "acct-2")
        self.assertEqual(bridge.health()["account_label"], "acct-2")
        doc = bridge.doctor()
        self.assertIn("helpers_ready", doc)
        self.assertIn("issues", doc)
    def test_rpc(self):
        r=bridge.rpc({"id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}})
        self.assertEqual(r["result"]["protocolVersion"],"2025-11-25")
        r=bridge.rpc({"id":2,"method":"tools/list"})
        self.assertEqual(len(r["result"]["tools"]),7)
        r=bridge.rpc({"id":3,"method":"tools/call","params":{"name":"submit","arguments":{"prompt":"test"}}})
        data=json.loads(r["result"]["content"][0]["text"])
        self.assertEqual(data["state"],"queued")
    def test_stdio_roundtrip(self):
        env=dict(os.environ,GEMINI_BRIDGE_ROOT=str(bridge.ROOT),PYTHONDONTWRITEBYTECODE="1")
        messages=[{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}},{"jsonrpc":"2.0","method":"notifications/initialized"},{"jsonrpc":"2.0","id":2,"method":"tools/list"},{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"health","arguments":{}}}]
        p=subprocess.run([sys.executable,"-B",str(bridge.HERE/"bridge.py"),"mcp"],input="\n".join(map(json.dumps,messages))+"\n",text=True,capture_output=True,env=env,check=True)
        replies=[json.loads(line) for line in p.stdout.splitlines()]
        self.assertEqual([r["id"] for r in replies],[1,2,3])
        self.assertFalse(json.loads(replies[-1]["result"]["content"][0]["text"])["worker_online"])

if __name__=="__main__": unittest.main(verbosity=2)
