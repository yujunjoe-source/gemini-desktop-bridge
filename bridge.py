#!/usr/bin/env python3
"""Local Gemini Desktop job queue + MCP (stdio). No tokens, no private endpoints."""
import argparse
import contextlib
import datetime as dt
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import uuid

HERE = Path(__file__).resolve().parent
ROOT = Path(os.environ.get("GEMINI_BRIDGE_ROOT", str(HERE / "spool"))).expanduser().resolve()
AX = HERE / "gemini-ax"
PDF_EXTRACT = HERE / "pdf-extract"
MAX_INLINE_CHARS = 200000
TERMINAL = {"completed", "needs_review", "cancelled", "failed", "quota_exceeded"}
KINDS = ["general", "research", "deep_research", "pdf_analysis", "code_review", "image", "video", "design", "critique"]
VERSION = "1.0.0-rc1"
QUOTA_MARKERS = (
    "you've reached your limit",
    "reached your usage limit",
    "reached the limit",
    "已达到使用上限",
    "已达上限",
    "额度已用完",
    "已用完额度",
)
BLOCKED_PATH_PARTS = {".ssh", ".aws", ".gnupg", ".kube", ".gemini", ".config", "Keychains"}
SKIP_DIR_NAMES = {".git", "node_modules", "__pycache__", ".venv", "venv", "dist", "build", ".next", ".mypy_cache", ".pytest_cache"}
MAX_INPUT_FILE_BYTES = 50 * 1024 * 1024
MAX_BUNDLE_BYTES = 2 * 1024 * 1024

def validate_input_path(raw_path, expect_dir=False):
    if not isinstance(raw_path, str) or not raw_path.strip() or "\t" in raw_path or "\n" in raw_path:
        raise ValueError("invalid input path")
    p = Path(raw_path).expanduser().resolve()
    home = Path.home().resolve()
    if p == home or p == Path("/"):
        raise ValueError("refusing home or root directory as input")
    root_resolved = ROOT.resolve()
    if p == root_resolved or root_resolved in p.parents or (p in root_resolved.parents and expect_dir):
        raise ValueError("refusing bridge spool directory as input")
    if any(part in BLOCKED_PATH_PARTS for part in p.parts):
        raise ValueError("refusing sensitive directory as input")
    if expect_dir:
        if not p.is_dir(): raise ValueError(f"input_dir does not exist: {p}")
    else:
        if not p.is_file(): raise ValueError(f"input_file does not exist: {p}")
        if p.stat().st_size > MAX_INPUT_FILE_BYTES: raise ValueError(f"input_file exceeds 50MB limit: {p.name}")
    return str(p)

def extract_readonly_files(files_list):
    inline_parts = []
    fallback_attach = []
    for fpath in files_list:
        p = Path(fpath)
        if p.suffix.lower() == ".pdf" and PDF_EXTRACT.exists():
            proc = subprocess.run([str(PDF_EXTRACT), str(p)], capture_output=True, text=True, encoding="utf-8", timeout=45)
            if proc.returncode == 0 and proc.stdout.strip() and "[SCANNED_OR_EMPTY_PDF]" not in proc.stdout:
                inline_parts.append(proc.stdout.strip())
                continue
            fallback_attach.append(str(p))
        else:
            raw = p.read_bytes()
            if b"\x00" not in raw[:4096]:
                try:
                    text = raw.decode("utf-8")
                    lines = text.splitlines()
                    numbered = "\n".join(f"{idx}: {line}" for idx, line in enumerate(lines, 1))
                    inline_parts.append(f"=== FILE: {p.name} ({len(lines)} lines) ===\n{numbered}")
                    continue
                except UnicodeDecodeError:
                    pass
            fallback_attach.append(str(p))
    return "\n\n".join(inline_parts), fallback_attach

def pack_readonly_dir(src_dir, out_file):
    root = Path(src_dir).resolve()
    chunks = [f"# READ-ONLY CODEBASE BUNDLE\n# Source: {root}\n"]
    total = len(chunks[0].encode("utf-8"))
    file_count = 0
    for p in sorted(root.rglob("*")):
        if any(part in SKIP_DIR_NAMES or part.startswith(".") for part in p.relative_to(root).parts):
            continue
        if not p.is_file() or p.is_symlink():
            continue
        raw = p.read_bytes()
        if b"\x00" in raw[:4096]:
            continue
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            continue
        rel = str(p.relative_to(root))
        lines = text.splitlines()
        numbered = "\n".join(f"{idx}: {line}" for idx, line in enumerate(lines, 1))
        block = f"\n=== FILE: {rel} ({len(lines)} lines) ===\n{numbered}\n"
        b = block.encode("utf-8")
        if total + len(b) > MAX_BUNDLE_BYTES:
            chunks.append(f"\n# [TRUNCATED: bundle reached {MAX_BUNDLE_BYTES} byte limit after {file_count} files]\n")
            break
        chunks.append(block)
        total += len(b)
        file_count += 1
    if file_count == 0:
        raise ValueError("input_dir contained no readable UTF-8 text files")
    Path(out_file).write_text("".join(chunks), encoding="utf-8")
    return str(out_file)

def now():
    return dt.datetime.now(dt.timezone.utc).isoformat()

def setup():
    os.umask(0o077)
    ROOT.mkdir(parents=True, exist_ok=True)
    (ROOT / "jobs").mkdir(exist_ok=True)

@contextlib.contextmanager
def lock(name, nonblock=False):
    setup()
    with (ROOT / name).open("a+") as f:
        fcntl.flock(f, fcntl.LOCK_EX | (fcntl.LOCK_NB if nonblock else 0))
        try:
            yield
        finally:
            fcntl.flock(f, fcntl.LOCK_UN)

def atomic(path, value):
    tmp = path.with_name(path.name + "." + uuid.uuid4().hex + ".tmp")
    tmp.write_text(json.dumps(value, ensure_ascii=False, indent=2), encoding="utf-8")
    os.replace(tmp, path)

def jobdir(job_id):
    if not isinstance(job_id, str) or not re.fullmatch(r"[a-f0-9]{32}", job_id):
        raise ValueError("invalid job_id")
    return ROOT / "jobs" / job_id

def read(job_id):
    return json.loads((jobdir(job_id) / "job.json").read_text(encoding="utf-8"))

def update(job_id, **changes):
    with lock("queue.lock"):
        j = read(job_id)
        j.update(changes, updated_at=now())
        atomic(jobdir(job_id) / "job.json", j)
    return j

def all_jobs():
    setup()
    jobs = []
    for p in (ROOT / "jobs").glob("*/job.json"):
        jobs.append(json.loads(p.read_text(encoding="utf-8")))
    return sorted(jobs, key=lambda j:j["created_at"])

def artifact_list(j):
    root = jobdir(j["job_id"]) / "artifacts"
    result = []
    for p in sorted(root.rglob("*")):
        if p.is_file() and not p.is_symlink() and p.resolve().is_relative_to(root.resolve()):
            result.append({"name": str(p.relative_to(root)), "path": str(p), "bytes": p.stat().st_size})
    return result

def summary(j):
    return {k:j[k] for k in ("job_id","kind","state","created_at","updated_at","timeout_seconds","expected_artifacts","artifact_dir")} | {"mode":j.get("mode","task"),"folder":j.get("folder"),"input_files":j.get("input_files",[]),"input_dir":j.get("input_dir"),"conversation_id":j.get("conversation_id",""),"message":j.get("message",""),"artifact_count":len(artifact_list(j)),"cancel_requested":j.get("cancel_requested",False)}

def submit(prompt, kind="general", expected_artifacts=None, timeout_seconds=1800, request_id=None, mode="auto", folder=None, input_files=None, input_dir=None):
    if not isinstance(prompt,str) or not prompt.strip() or len(prompt)>60000:
        raise ValueError("prompt must be 1–60000 characters")
    if kind not in KINDS: raise ValueError("unsupported kind")
    if mode not in ("auto","standard","task"): raise ValueError("unsupported mode")
    files_list = []
    if input_files is not None:
        if not isinstance(input_files, list) or len(input_files) > 10:
            raise ValueError("input_files must be a list of up to 10 file paths")
        files_list = [validate_input_path(f, expect_dir=False) for f in input_files]
    norm_dir = validate_input_path(input_dir, expect_dir=True) if input_dir is not None else None
    has_attachments = bool(files_list or norm_dir)
    effective_mode=("standard" if (kind in ("image","video","deep_research") or (has_attachments and folder is None)) else "task") if mode=="auto" else mode
    if kind=="video" and effective_mode=="task": raise ValueError("Video tool is unavailable in Task mode; use auto or standard")
    if kind=="deep_research" and effective_mode=="task": raise ValueError("Deep Research tool is unavailable in Task mode; use auto or standard")
    if folder is not None:
        if not isinstance(folder,str) or not 1<=len(folder.strip())<=128 or ".." in folder:
            raise ValueError("invalid folder name")
        folder=folder.strip()
        if effective_mode!="task": raise ValueError("folder attachment is only available in Task mode")
    if type(timeout_seconds) is not int or not 60<=timeout_seconds<=7200: raise ValueError("timeout_seconds must be 60–7200")
    expected = expected_artifacts or []
    if not isinstance(expected,list) or len(expected)>30 or any(not isinstance(n,str) or not n or n in (".","..") or "/" in n or "\\" in n for n in expected):
        raise ValueError("expected_artifacts must contain plain filenames")
    if len(set(expected)) != len(expected): raise ValueError("duplicate artifact name")
    if request_id is not None and (not isinstance(request_id,str) or not 1<=len(request_id)<=128): raise ValueError("invalid request_id")
    with lock("queue.lock"):
        for j in all_jobs():
            if request_id and j.get("request_id")==request_id:
                if (j["prompt"],j["kind"],j["expected_artifacts"],j["timeout_seconds"],j.get("mode","task"),j.get("folder"),j.get("input_files",[]),j.get("input_dir")) != (prompt,kind,expected,timeout_seconds,effective_mode,folder,files_list,norm_dir):
                    raise ValueError("request_id already exists with a different task")
                return summary(j)
        job_id=uuid.uuid4().hex
        path=jobdir(job_id); path.mkdir(); (path/"artifacts").mkdir()
        inline_chunks = []
        attach_paths = []
        if files_list:
            txt, fallback = extract_readonly_files(files_list)
            if txt: inline_chunks.append(txt)
            attach_paths.extend(fallback)
        if norm_dir:
            bundle = pack_readonly_dir(norm_dir, path / "repo-readonly-bundle.txt")
            btxt = Path(bundle).read_text(encoding="utf-8")
            if sum(len(c) for c in inline_chunks) + len(btxt) <= MAX_INLINE_CHARS:
                inline_chunks.append(btxt)
            else:
                attach_paths.append(bundle)
        if inline_chunks:
            merged_inline = "\n\n".join(inline_chunks)
            if len(merged_inline) <= MAX_INLINE_CHARS:
                (path / "inline-context.txt").write_text(merged_inline, encoding="utf-8")
            else:
                overflow = path / "inline-overflow-bundle.txt"
                overflow.write_text(merged_inline, encoding="utf-8")
                attach_paths.append(str(overflow))
        j={"job_id":job_id,"kind":kind,"mode":effective_mode,"folder":folder,"input_files":files_list,"input_dir":norm_dir,"attach_paths":attach_paths,"prompt":prompt,"state":"queued","created_at":now(),"updated_at":now(),"timeout_seconds":timeout_seconds,"request_id":request_id,"expected_artifacts":expected,"artifact_dir":str(path/"artifacts"),"message":"Waiting for local worker"}
        atomic(path/"job.json",j)
    return summary(j)

def status(job_id): return summary(read(job_id))
def result(job_id):
    j=read(job_id)
    p=jobdir(job_id)/"response.md"
    response=p.read_text(encoding="utf-8") if p.exists() else ""
    return dict(summary(j), response=response[:16000], response_truncated=len(response)>16000, response_path=str(p) if p.exists() else None,artifacts=artifact_list(j))

def cancel(job_id):
    with lock("queue.lock"):
        j=read(job_id)
        if j["state"]=="queued":
            j.update(state="cancelled",message="Cancelled before submission")
        elif j["state"] in ("submitting","running"):
            j.update(cancel_requested=True,message="Cancellation requested; worker checks task identity before stopping")
        else: return summary(j)
        j["updated_at"]=now(); atomic(jobdir(job_id)/"job.json",j)
        return summary(j)
def get_jobs(limit=20):
    if type(limit) is not int or not 1<=limit<=100: raise ValueError("limit must be 1–100")
    return [summary(j) for j in reversed(all_jobs()[-limit:])]
def capabilities():
    return {
        "version": VERSION,
        "modes": ["auto", "standard", "task"],
        "kinds": KINDS,
        "standard_only_kinds": ["image", "video", "deep_research"],
        "auto_export": {"image_standard_png": True, "video_mp4": False},
        "deep_research_auto_start_plan": True,
        "deep_research_canvas_report": True,
        "readonly_file_attachments": True,
        "readonly_codebase_bundler": True,
        "conversation_id_tracking": True,
        "worker_persistent_pause_resume": True,
        "quota_exceeded_detection": True,
        "manual_account_switch_resume": True,
        "local_folder_binding": "task_preauthorized_menu_or_readonly_attachments",
    }

def current_account_label():
    p = ROOT / "account.json"
    if not p.exists(): return None
    try: return json.loads(p.read_text(encoding="utf-8")).get("account_label")
    except Exception: return None

def resume(account_label=None):
    setup()
    if account_label is not None:
        if not isinstance(account_label, str) or not 1 <= len(account_label.strip()) <= 64:
            raise ValueError("account_label must be 1–64 characters")
        atomic(ROOT / "account.json", {"account_label": account_label.strip(), "updated_at": now()})
    p = ROOT / "paused.json"
    was_paused = p.exists()
    if was_paused:
        p.unlink(missing_ok=True)
    return {"resumed": True, "was_paused": was_paused, "account_label": current_account_label(), "queue_root": str(ROOT)}

def doctor():
    setup()
    helpers = {name: (HERE / name).is_file() and os.access(HERE / name, os.X_OK) for name in ("gemini-ax", "media-export", "pdf-extract")}
    probe_ok, probe_info = False, None
    if helpers["gemini-ax"]:
        try:
            probe_info = ax("probe")
            probe_ok = True
        except Exception as e:
            probe_info = str(e)
    h = health()
    launch_agent = (Path.home() / "Library/LaunchAgents/com.gemini-desktop-bridge.worker.plist").is_file()
    issues = []
    if sys.platform != "darwin":
        issues.append("macOS is required for the native Accessibility driver.")
    if not all(helpers.values()):
        issues.append("Missing compiled native helpers. Run: ./build.sh")
    if not probe_ok:
        issues.append(f"Gemini Desktop probe failed: {probe_info}")
    if not h.get("worker_online"):
        issues.append("Local worker is offline or paused. Start via LaunchAgent or: python3 -B bridge.py worker")
    return {
        "ok": len(issues) == 0,
        "version": VERSION,
        "platform": sys.platform,
        "python": sys.version.split()[0],
        "install_dir": str(HERE),
        "queue_root": str(ROOT),
        "launch_agent_installed": launch_agent,
        "helpers_ready": helpers,
        "probe_ok": probe_ok,
        "probe": probe_info,
        "worker_online": h.get("worker_online", False),
        "worker_state": (h.get("worker") or {}).get("state"),
        "account_label": current_account_label(),
        "issues": issues,
    }

def health():
    setup()
    p=ROOT/"heartbeat.json"
    try:
        info=json.loads(p.read_text())
        age=time.time()-info["epoch"]
        return {"worker_online":0<=age<90 and info.get("state") in ("starting","idle","submitting","running"),"age_seconds":round(age,1),"worker":info,"account_label":current_account_label(),"queue_root":str(ROOT),"capabilities":capabilities()}
    except (FileNotFoundError,ValueError,KeyError):
        return {"worker_online":False,"account_label":current_account_label(),"queue_root":str(ROOT),"capabilities":capabilities(),"message":"Start worker in a user-authorized terminal or via LaunchAgent"}

def ax(cmd, marker=None, prompt=None, mode=None, tool=None, folder=None, attach_paths=None, conv_id=None):
    if cmd == "status" and conv_id:
        args=[str(AX),cmd,marker,conv_id]
    else:
        files_arg = "\t".join(attach_paths) if attach_paths else "none"
        args=[str(AX),cmd]+([marker] if marker else [])+([mode,tool or "none",folder or "none",files_arg] if mode else [])
    p=subprocess.run(args,input=prompt,text=True,encoding="utf-8",capture_output=True,timeout=90)
    try: out=json.loads(p.stdout)
    except ValueError: raise RuntimeError("native helper returned invalid output (check worker terminal)")
    if p.returncode or not out.get("ok"): raise RuntimeError(out.get("error","native helper failed"))
    return out

def heartbeat(state, job_id=None, message=""):
    atomic(ROOT/"heartbeat.json",{"epoch":time.time(),"state":state,"job_id":job_id,"message":message})

def build_prompt(j):
    marker="BRIDGE_JOB_"+j["job_id"]
    done="BRIDGE_DONE_"+j["job_id"]
    output=""
    if j["kind"] in ("image","video"): return marker+"\n"+j["prompt"]+"\n(Internal job marker is not part of the media; do not render it.)"
    if j["expected_artifacts"]:
        output=f"\nDeliverables: save these exact filenames to the explicitly authorized folder {j['artifact_dir']}: {', '.join(j['expected_artifacts'])}. Do not claim success if unable to save; report what is missing."
    inline_path = jobdir(j["job_id"]) / "inline-context.txt"
    inline_block = ""
    if inline_path.exists():
        inline_block = "\n\n=== READ-ONLY INPUT CONTENT (EXTRACTED LOCALLY) ===\n" + inline_path.read_text(encoding="utf-8") + "\n=== END OF READ-ONLY INPUT CONTENT ==="
    return (marker+"\n"+j["prompt"]+inline_block+output+"\n\nExecute this as one standalone task. Use only permitted tools/data; do not modify unrelated files, send messages, purchase anything or expand permissions. Report blockers honestly. End the final answer with "+done+" only if successfully completed.")

def claim():
    with lock("queue.lock"):
        for j in all_jobs():
            if j["state"]=="queued":
                j.update(state="submitting",updated_at=now(),message="Submitting to Gemini Desktop")
                atomic(jobdir(j["job_id"])/"job.json",j)
                return j
    return None

def export_image(j):
    if len(j["expected_artifacts"])!=1 or not j["expected_artifacts"][0].lower().endswith(".png"):
        raise ValueError("automatic image export supports exactly one PNG filename")
    p=jobdir(j["job_id"])/"artifacts"/j["expected_artifacts"][0]
    if p.exists(): raise ValueError("refusing to overwrite existing artifact")
    proc=subprocess.run([str(HERE/"media-export"),j["job_id"],str(p)],cwd=str(HERE),capture_output=True,text=True,timeout=45)
    data=json.loads(proc.stdout)
    if proc.returncode or not data.get("ok"): raise RuntimeError(data.get("error","image export failed"))
    if not p.is_file() or p.stat().st_size<=0: raise RuntimeError("PNG not found after export")
    return data

def execute(j, native=ax, sleep=time.sleep, exporter=export_image):
    i=j["job_id"]; marker="BRIDGE_JOB_"+i
    # No automatic re-submit: a timeout can be ambiguous after Send.
    try:
        if read(i).get("cancel_requested"): return update(i,state="cancelled",message="Cancelled before send")
        heartbeat("submitting",i)
        sub_res = native("submit",marker,build_prompt(j),j.get("mode","task"),j["kind"] if j["kind"] in ("image","video","deep_research") else "none",j.get("folder") or "none",j.get("attach_paths") or None)
        conv_id = sub_res.get("conversation_id","") if isinstance(sub_res, dict) else ""
        update(i,state="running",conversation_id=conv_id,message="Gemini accepted the task")
        deadline=time.monotonic()+j["timeout_seconds"]
        quiet_since=None
        plan_confirmed=False
        while time.monotonic()<deadline:
            heartbeat("running",i)
            s=native("status",marker,None,None,None,None,None,conv_id) if conv_id else native("status",marker)
            if not s.get("matched"):
                return update(i,state="needs_review",message="Active conversation changed; task not retried. Check Gemini manually.")
            if read(i).get("cancel_requested") and s.get("running"):
                native("cancel",marker)
                return update(i,state="needs_review",message="Stop pressed; verify cancellation in Gemini (no automatic retry)")
            if s.get("running"): quiet_since=None
            if not s.get("running"):
                if j["kind"]=="deep_research" and s.get("plan_confirm_present") and not plan_confirmed:
                    heartbeat("running",i,"Confirming Deep Research plan")
                    native("confirm_plan",marker)
                    plan_confirmed=True
                    quiet_since=None
                    sleep(4)
                    continue
                is_media=j["kind"] in ("image","video")
                if is_media and not s.get(j["kind"]+"_present"):
                    # Media backend can temporarily show a no-response banner before asset arrives.
                    if quiet_since is None: quiet_since=time.monotonic()
                    if time.monotonic()-quiet_since<90:
                        sleep(3); continue
                response=s.get("canvas_report","") if (j["kind"]=="deep_research" and s.get("canvas_present")) else s.get("response","")
                if response:
                    (jobdir(i)/"response.md").write_text(response,encoding="utf-8")
                names={a["name"] for a in artifact_list(j) if a["bytes"]>0}
                missing=set(j["expected_artifacts"])-names
                if j["kind"]=="image" and s.get("image_present") and missing:
                    heartbeat("running",i,"Waiting for generated image payload to load")
                    sleep(4)
                    heartbeat("running",i,"Exporting generated image via native UI")
                    try:
                        exporter(j)
                    except RuntimeError as ex:
                        if "No image copied" not in str(ex): raise
                        heartbeat("running",i,"Image payload still loading; retrying export once")
                        sleep(6)
                        exporter(j)
                    names={a["name"] for a in artifact_list(j) if a["bytes"]>0}
                    missing=set(j["expected_artifacts"])-names
                is_media=j["kind"] in ("image","video")
                media_ready=s.get(j["kind"]+"_present",False) if is_media else False
                deep_ready=(j["kind"]=="deep_research" and plan_confirmed and (s.get("canvas_present") or s.get("done_marker") or len(response.strip())>=500))
                if s.get("response_present") and (deep_ready or (s.get("done_marker") if not is_media else media_ready and bool(j["expected_artifacts"]))) and not missing:
                    return update(i,state="completed",message="Result detected; requested files exist (content not yet validated)")
                if (not is_media) and ("Access denied by sandbox" in response or "已连接文件夹列表为空" in response):
                    return update(i,state="failed",message="Blocked by Gemini per-conversation folder sandbox (no side effects); connect allowed folder before retrying.")
                low_resp = response.lower()
                if any(km in low_resp for km in QUOTA_MARKERS):
                    return update(i,state="quota_exceeded",message="Current Gemini Desktop account reached its usage limit. Switch account manually in Gemini Desktop and call resume.")
                return update(i,state="needs_review",message="No verified completion marker or missing output files: "+", ".join(sorted(missing))+". Inspect Gemini; do not automatically retry.")
            sleep(3)
        return update(i,state="needs_review",message="Timeout; Gemini may still be running. Inspect before another dispatch.")
    except Exception as e:
        return update(i,state="needs_review",message=str(e)+"; no automatic retry")

def worker(once=False):
    setup()
    try:
        with lock("worker.lock",nonblock=True):
            heartbeat("starting")
            # Interrupted submissions MUST NOT be retried.
            for j in all_jobs():
                if j["state"] in ("submitting","running"):
                    update(j["job_id"],state="needs_review",message="Worker restarted; previous submission unknown. Inspect Gemini before continuing.")
            try:
                while True:
                    try:
                        ax("probe")
                        break
                    except RuntimeError as e:
                        if "Accessibility permission missing" in str(e):
                            raise
                        heartbeat("waiting_for_gemini", None, str(e))
                        if once: return 2
                        time.sleep(5)
                while True:
                    pause_file = ROOT / "paused.json"
                    if pause_file.exists():
                        try:
                            pinfo = json.loads(pause_file.read_text(encoding="utf-8"))
                        except Exception:
                            pinfo = {"job_id": None, "message": "Paused for manual inspection"}
                        heartbeat("paused", pinfo.get("job_id"), pinfo.get("message", ""))
                        if once: return 2
                        time.sleep(3)
                        continue
                    heartbeat("idle")
                    j=claim()
                    if j:
                        done=execute(j)
                        print(json.dumps(summary(done),ensure_ascii=False),flush=True)
                        if done["state"] in ("needs_review", "quota_exceeded"):
                            atomic(pause_file, {"job_id": j["job_id"], "reason": done["state"], "message": done["message"], "paused_at": now()})
                            heartbeat("paused",j["job_id"],done["message"])
                            print(f"Worker paused ({done['state']}); call resume tool after resolving.",file=sys.stderr)
                            if once: return 2
                    if once: return 0
                    if not j: time.sleep(2)
            finally:
                # retain pause state but mark offline immediately
                if not (ROOT/"heartbeat.json").exists() or json.loads((ROOT/"heartbeat.json").read_text()).get("state")!="paused": heartbeat("offline")
    except BlockingIOError:
        print("Worker already running",file=sys.stderr); return 2
    except Exception as e:
        print(str(e),file=sys.stderr); return 2

def schema(props, required=()):
    return {"type":"object","properties":props,"required":list(required),"additionalProperties":False}
STR={"type":"string"}
JID={"type":"string","pattern":"^[a-f0-9]{32}$"}
TOOLS={
 "submit":("Queue one self-contained Gemini Desktop task. Returns job_id immediately. Supports readonly input_files (PDFs/docs) and input_dir (auto-packed readonly codebase). Never delegate secrets or unauthorized work. Use request_id for safe retries.",schema({"prompt":STR,"kind":{"type":"string","enum":KINDS},"expected_artifacts":{"type":"array","items":STR},"timeout_seconds":{"type":"integer","minimum":60,"maximum":7200},"request_id":STR,"mode":{"type":"string","enum":["auto","standard","task"]},"folder":STR,"input_files":{"type":"array","items":STR},"input_dir":STR},["prompt"]),submit),
 "status":("Check one task; terminal needs_review means manual inspection, not automatic retry.",schema({"job_id":JID},["job_id"]),status),
 "result":("Return bounded response, local file paths and artifact manifest. Inspect evidence before acceptance.",schema({"job_id":JID},["job_id"]),result),
 "list":("List recent jobs.",schema({"limit":{"type":"integer","minimum":1,"maximum":100}}),get_jobs),
 "cancel":("Cancel a queued job, or request a checked stop for an active task.",schema({"job_id":JID},["job_id"]),cancel),
 "health":("Check whether local desktop worker is online.",schema({}),health),
 "resume":("Resume a paused desktop worker after manual inspection of needs_review or manual account switch after quota_exceeded.",schema({"account_label":STR}),resume),
}

def rpc(req):
    method=req.get("method")
    if "id" not in req: return None
    base={"jsonrpc":"2.0","id":req["id"]}
    params=req.get("params") or {}
    try:
        if method=="initialize":
            v=params.get("protocolVersion")
            r={"protocolVersion":v if v in ("2024-11-05","2025-03-26","2025-06-18","2025-11-25") else "2025-11-25","capabilities":{"tools":{}},"serverInfo":{"name":"gemini-desktop","version":VERSION},"instructions":"Use health before submit. Dispatch one-shot tasks; do other work while queued. No API key. Wait for completed or needs_review; never auto-retry needs_review."}
        elif method=="ping": r={}
        elif method=="tools/list": r={"tools":[{"name":n,"description":d,"inputSchema":s} for n,(d,s,f) in TOOLS.items()]}
        elif method=="tools/call":
            try:
                name=params["name"]; _,s,f=TOOLS[name]
                args=params.get("arguments") or {}
                if not isinstance(args,dict) or set(args)-set(s["properties"]) or not set(s["required"])<=set(args):
                    raise ValueError("invalid tool arguments")
                data=f(**args)
                r={"content":[{"type":"text","text":json.dumps(data,ensure_ascii=False)}],"isError":False}
            except Exception as e:
                r={"content":[{"type":"text","text":str(e)}],"isError":True}
        else: return dict(base,error={"code":-32601,"message":"Method not found"})
        return dict(base,result=r)
    except Exception as e: return dict(base,error={"code":-32602,"message":str(e)})

def mcp():
    for line in sys.stdin:
        try:
            req=json.loads(line); response=rpc(req)
            if response is not None: print(json.dumps(response,ensure_ascii=False),flush=True)
        except Exception:
            print(json.dumps({"jsonrpc":"2.0","id":None,"error":{"code":-32700,"message":"Invalid JSON-RPC message"}}),flush=True)

def main():
    p=argparse.ArgumentParser(); sub=p.add_subparsers(dest="command",required=True)
    sub.add_parser("mcp"); sub.add_parser("probe"); sub.add_parser("health"); sub.add_parser("doctor")
    rs=sub.add_parser("resume"); rs.add_argument("--account-label")
    w=sub.add_parser("worker"); w.add_argument("--once",action="store_true")
    s=sub.add_parser("submit"); s.add_argument("prompt"); s.add_argument("--kind",choices=KINDS,default="general"); s.add_argument("--artifact",action="append",default=[]); s.add_argument("--timeout",type=int,default=1800); s.add_argument("--request-id"); s.add_argument("--mode",choices=["auto","standard","task"],default="auto"); s.add_argument("--folder"); s.add_argument("--input-file",action="append",default=[]); s.add_argument("--input-dir")
    for cmd in ("status","result","cancel"): sub.add_parser(cmd).add_argument("job_id")
    l=sub.add_parser("list"); l.add_argument("--limit",type=int,default=20)
    a=p.parse_args(); setup()
    if a.command=="mcp": mcp(); return
    if a.command=="worker": sys.exit(worker(a.once))
    if a.command=="probe": data=ax("probe")
    elif a.command=="submit": data=submit(a.prompt,a.kind,a.artifact,a.timeout,a.request_id,a.mode,a.folder,a.input_file or None,a.input_dir)
    elif a.command=="list": data=get_jobs(a.limit)
    elif a.command=="health": data=health()
    elif a.command=="doctor": data=doctor()
    elif a.command=="resume": data=resume(a.account_label)
    else: data=TOOLS[a.command][2](a.job_id)
    print(json.dumps(data,ensure_ascii=False,indent=2))
if __name__=="__main__":
    main()
