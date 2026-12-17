"""Exercise an isolated PocketBase instance and a disposable Moto S3 bucket."""
import os
import io
import wave
import shutil
import base64
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time
import urllib.request
import re

import boto3
from moto.server import ThreadedMotoServer
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1]

def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]

def check_themes(page):
    def luminance(rgb):
        values = [int(c)/255 for c in re.findall(r"\d+", rgb)]
        return sum(w * (x/12.92 if x <= .04045 else ((x+.055)/1.055)**2.4)
                   for w, x in zip([.2126,.7152,.0722], values))
    palette = page.get_by_label("Palette")
    mode = page.get_by_label("Appearance")
    page.set_viewport_size({"width":375, "height":812})
    for theme, count in [("Retro",5), ("Comic",10), ("Shad",10)]:
        page.get_by_role("button", name="Theme", exact=True).click()
        page.get_by_role("button", name=theme, exact=True).click()
        assert palette.locator("option").count() == count
        for i in range(count):
            palette.select_option(index=i)
            for appearance in ["Light","Dark"]:
                mode.select_option(appearance)
                page.wait_for_function("v => getComputedStyle(document.querySelector('#arcane-root')).colorScheme === v",
                                       arg=appearance.lower())
                pairs = page.evaluate("""() => ['.panel','input','button.primary','select'].map(tag=>{
                    const s = getComputedStyle(document.querySelector(tag))
                    return [s.color,s.backgroundColor]
                })""")
                for fg,bg in pairs:
                    a,b=sorted([luminance(fg),luminance(bg)])
                    assert (b+.05)/(a+.05) >= 4.5, (theme,i,appearance,fg,bg)
                assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        choice = palette.input_value()
        page.reload()
        assert palette.input_value() == choice and mode.input_value() == "Dark"
    page.set_viewport_size({"width":1280, "height":800})
    print("All 25 palettes passed light, dark, narrow layout and reload checks.")

SIZES = [(320,568),(360,740),(390,844),(412,915),(480,320),(579,360),
         (580,360),(581,420),(667,375),(768,1024),(839,700),(840,700),
         (841,700),(1024,768),(1099,620),(1100,620),(1101,620),
         (1366,768),(1920,1080),(2560,1080),(3440,1440)]

def layouts(page, stage):
    for w,h in SIZES:
        page.set_viewport_size({"width":w,"height":h})
        issues = page.evaluate("""() => {
            const issues = []
            if(document.documentElement.scrollWidth > innerWidth) issues.push("scroll")
            for(const el of document.querySelectorAll("button,select,input,dialog[open],video,img,audio")) {
                const b = el.getBoundingClientRect()
                if(!b.width) continue
                if(b.left < -1 || b.right > innerWidth+1 ||
                  (el.matches("button,select,input") && (b.width<43.9 || b.height<43.9)) ||
                  (el.closest("dialog") && (b.top < -1 || b.bottom > innerHeight+1)))
                    issues.push([el.tagName,el.className,b.x,b.y,b.width,b.height])
            }
            return issues
        }""")
        assert not issues, (stage,w,h,issues)
        gallery = os.getenv("R2DRIVE_WEB_GALLERY")
        if gallery and w in (320,390,667,768,1366,3440):
            page.screenshot(path=f"{gallery}/{stage}-{w}.png")
    page.set_viewport_size({"width":1280,"height":800})
    print(f"{stage} passed {len(SIZES)} sizes")

def exercise(origin, endpoint):
    email = secrets.token_hex(8) + "@example.org"
    password = "fixture-user-password"
    phrase = "synthetic-key-12345"
    s3 = boto3.client("s3", endpoint_url=endpoint, aws_access_key_id="example",
                      aws_secret_access_key="example-secret", region_name="us-east-1")
    s3.create_bucket(Bucket="bucket")
    s3.put_bucket_cors(Bucket="bucket", CORSConfiguration={"CORSRules": [
        {"AllowedOrigins":[origin], "AllowedMethods":["GET","PUT","HEAD","DELETE","POST"],
         "AllowedHeaders":["*"], "ExposeHeaders":["ETag"]}
    ]})
    s3.put_object(Bucket="bucket", Key="hello.txt", Body=b"fixture")
    s3.put_object(Bucket="bucket", Key="z"*135+".txt", Body=b"long name")
    samples=io.BytesIO()
    with wave.open(samples,"wb") as sound:
        sound.setparams((1,2,8000,0,"NONE","NONE"))
        sound.writeframes(bytes(8000*2*8))
    s3.put_object(Bucket="bucket", Key="silence.WAV", Body=samples.getvalue(), ContentType="audio/wav")
    pixel=base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
    s3.put_object(Bucket="bucket", Key="sample.png", Body=pixel, ContentType="image/png")
    if shutil.which("ffmpeg"):
        video = subprocess.check_output(["ffmpeg","-v","error","-f","lavfi","-i",
            "testsrc2=size=160x90:rate=12","-t","5","-c:v","libvpx-vp9","-f","webm","pipe:1"])
        s3.put_object(Bucket="bucket",Key="sample.webm",Body=video,ContentType="video/webm")
    with sync_playwright() as playwright:
        webkit = os.getenv("R2DRIVE_WEBKIT") == "1"
        browser = (playwright.webkit if webkit else playwright.chromium).launch(headless=True)
        page = browser.new_page(has_touch=True,is_mobile=webkit)
        page.set_default_timeout(10000)
        def click(label):
            page.get_by_role("button", name=label, exact=True).click()
        def login(button):
            page.goto(origin)
            page.fill("#email", email)
            page.fill("#password", password)
            page.fill("#phrase", phrase)
            click(button)
        page.goto(origin)
        check_themes(page)
        layouts(page,"login")
        login("Create account")
        click("Add bucket")
        click("S3")
        layouts(page,"add")
        for field, value in {"name":"Test","host":endpoint,"bucket":"bucket","access":"example",
                             "secret":"example-secret","region":"us-east-1"}.items():
            page.fill("#"+field, value)
        click("Test and save")
        click("Test / bucket")
        page.get_by_text("hello.txt").wait_for()
        for style in ("Retro","Comic","Shad"):
            click(style)
            layouts(page,style)
        page.set_viewport_size({"width":320,"height":568})
        page.get_by_role("button",name="Upload",exact=True).tap()
        page.locator("#files").wait_for()
        click("Hide")
        assert not page.locator("#files").is_visible()
        search=page.get_by_label("Filter loaded files")
        search.fill("HELLO")
        page.locator(".entry").first.wait_for()
        assert page.locator(".entry").count()==1
        page.get_by_label("Options for hello.txt").tap()
        page.get_by_role("button",name="Open file",exact=True).wait_for()
        page.get_by_label("Options for hello.txt").tap()
        search.fill("")
        click("sample.png")
        page.wait_for_function("() => document.querySelector('#file-preview[open] img')?.naturalWidth === 1")
        layouts(page,"image")
        page.keyboard.press("Escape")
        page.locator("#file-preview").wait_for(state="detached")
        for tag,filename in [("audio","silence.WAV"),("video","sample.webm")]:
            if tag=="video" and not shutil.which("ffmpeg"):
                continue
            click(filename)
            page.wait_for_function("tag => document.querySelector('#file-preview[open] '+tag)?.readyState >= 2",arg=tag)
            player = page.locator("#file-preview "+tag)
            assert player.evaluate("el => el.controls")
            layouts(page,tag)
            player.evaluate("async el => {await el.play(); el.currentTime=2}")
            page.wait_for_function("tag => document.querySelector('#file-preview '+tag).currentTime > 2", arg=tag)
            click("Close preview")
            page.locator("#file-preview").wait_for(state="detached")
            print(f"Browser {tag} playback and seek passed")
        page.set_input_files("#files", {"name":"upload.txt","mimeType":"text/plain","buffer":b"web upload"})
        page.on("dialog", lambda dialog:dialog.accept())
        click("Upload selected files")
        page.get_by_text("upload.txt").wait_for()
        assert s3.get_object(Bucket="bucket",Key="upload.txt")["Body"].read() == b"web upload"
        page.set_input_files("#files", {"name":"upload.txt","mimeType":"text/plain","buffer":b"changed"})
        click("Upload selected files")
        page.get_by_text("0 uploaded, 1 skipped.").wait_for()
        assert s3.get_object(Bucket="bucket",Key="upload.txt")["Body"].read() == b"web upload"
        page.locator(".panel.wide").evaluate('''el => {
            const dataTransfer = new DataTransfer()
            dataTransfer.items.add(new File(["drop content"],"dropped.txt"))
            for (const type of ["dragover","drop"])
                el.dispatchEvent(new DragEvent(type,{dataTransfer,bubbles:true,cancelable:true}))
        }''')
        page.get_by_text("dropped.txt",exact=True).wait_for()
        assert s3.get_object(Bucket="bucket",Key="dropped.txt")["Body"].read() == b"drop content"
        click("Lock")
        page.get_by_text("Unlock",exact=True).wait_for()
        if os.getenv("TEST_DESKTOP_SYNC") == "1":
            subprocess.run([str(ROOT/"tooling/macos.sh"),"test","test/vault_test.dart"],
                           env={**os.environ,"R2DRIVE_TEST_EMAIL":email,"R2DRIVE_TEST_SERVER":origin}, check=True)
            login("Unlock")
            page.get_by_text("Synthetic / test-bucket").wait_for()
        email = secrets.token_hex(8) + "@example.org"
        login("Create account")
        page.get_by_text("Add an R2 or S3 bucket",exact=False).wait_for()
        assert page.get_by_text("Test / bucket").count() == 0
        print("Vault isolation, direct uploads and conflict protection passed.")
        browser.close()

def main():
    port = free_port()
    origin = f"http://127.0.0.1:{port}"
    with tempfile.TemporaryDirectory() as root:
        # Fresh PocketBase installs launch the setup page in the system browser.
        # Initialize only this disposable database before starting the server.
        flags = [f"--dir={root}", "--migrationsDir="+str(ROOT/"server/pb_migrations")]
        subprocess.run(["pocketbase","superuser","create","fixture@example.org",
                        secrets.token_hex(24),*flags], check=True, stdout=subprocess.DEVNULL)
        with subprocess.Popen(["pocketbase","serve",f"--http=127.0.0.1:{port}",*flags,
                               "--publicDir="+str(ROOT/"apps/web/build")],
                              stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL) as pb:
            try:
                for _ in range(50):
                    try:
                        urllib.request.urlopen(origin+"/api/health",timeout=1).close()
                        break
                    except OSError:
                        time.sleep(.1)
                else:
                    raise RuntimeError("Test PocketBase failed to start")
                s3_port=free_port()
                server = ThreadedMotoServer(ip_address="127.0.0.1",port=s3_port)
                server.start()
                try:
                    exercise(origin, f"http://127.0.0.1:{s3_port}")
                finally:
                    server.stop()
            finally:
                pb.terminate()

if __name__ == "__main__":
    main()
