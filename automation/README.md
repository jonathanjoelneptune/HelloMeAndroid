# Windows publisher

## Independent page updates

For an enrolled PC run `git pull --ff-only` and `.\automation\Install.ps1 -Pages HelloMePages` from the distribution checkout. This creates a separate public download repository, adds a dedicated write deploy key, stores separate SSH and page signing credentials as Actions secrets in the private source repository and commits only the public verification key and destination there. Use the HelloMeAndroid destination only if you explicitly want the deploy key to have write access to your existing APK repository. The setup waits for the pinned Android workflow and reuses the existing signing account. Leave the console open. Future page pushes use only GitHub. Keep write access to the source and workflows restricted. To revoke page access, delete the deploy key in the destination and the two HELLO_PAGE secrets in the source. A new verification key requires an APK upgrade.

Run once as the Windows user who created the existing APK signing key. Use Node 22+, GitHub CLI, Android Studio and Android SDK Build-Tools 35.0.0. The installer can install the GitHub CLI via winget. Complete browser sign-in with a GitHub account that can read the private source builds and publish this repository's releases. Do not paste GitHub credentials or passwords into chat.

From this folder, using Windows PowerShell, run:

~~~powershell
.\Install.ps1
~~~

Read the preflight message. Type ENABLE only if recurring automatic publication is intended. Enter the existing keystore password at the hidden prompt. Do not create a new key. The installer checks the certificate against the existing fingerprint in the Windows profile's .hello-me folder. It registers HelloMeAndroid-Publisher and runs once immediately, at login and every 15 minutes while signed in. Do not install under another user. The installed code is a fixed copy in %LOCALAPPDATA%\HelloMeAndroid-Publisher. No code is pulled or executed from GitHub by the task.

The password is stored in password.xml protected by Windows DPAPI for this Windows account and machine. Processes running as this user can still access it. Keep this Windows account secure. No keystore, password, machine credentials or GitHub token is included in the APK. Back up the original preview.p12 and preview.sha256 offline and store the password separately.

## Switch an existing publisher to main

From the distribution checkout run `git pull --ff-only`, then `.\automation\Install.ps1 -UseMain`. The command checks the latest Android run, replaces only the local publisher script and starts the existing scheduled task. It keeps the signing key, stored password and schedule. If the build is still running, retry after it finishes.

The private source repository now builds the same participant files on main for web and Android. The newest matching push must have passed. A running or failed build blocks older releases. The publisher checks again before signing and uploading. The previous publisher remains in the local publisher folder as previous.mjs.

## Trust and recovery

Anyone able to change the trusted Android source branch can influence what this PC signs. Restrict write access and review changes to that branch. The publisher accepts only passing push builds from the configured repository, branch and workflow. It pins the workflow file digest, checks the artifact identity and SHA-256, verifies the input signature and package, enforces increasing build numbers and checks the final signing certificate. It uploads only Hello-me.apk to a draft release and verifies the uploaded digest before making the release latest. The publisher never publishes a keystore or deletes local vaults.

A changed workflow, expired build, missing fingerprint, unexpected artifact, or interrupted draft stops publication. Inspect the GitHub release and task status. A draft left after failure needs review before publication or removal. Do not remove published releases to force a downgrade. If the pinned workflow changes, review that change and update the trusted publisher manually. Releases are visible according to this repository's visibility setting.

~~~powershell
.\Install.ps1 -Check
.\Install.ps1 -Remove
~~~

Check shows the last status. Remove unregisters the task and deletes its encrypted password, leaving the original key and existing releases alone. Run Install.ps1 again to change the stored password or install a reviewed publisher update. For an immediate manual check after setup use:

~~~powershell
Start-ScheduledTask -TaskName HelloMeAndroid-Publisher
~~~

## Windowless scheduled checks

For an existing publisher, run this once from the distribution checkout as the same signing user when the task is idle.

```powershell
git pull --ff-only
if ($LASTEXITCODE -eq 0) {
    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\automation\Install.ps1 -RepairTask
}
```

This builds a small Windows application with the built-in .NET Framework compiler and changes only the scheduled action. It keeps the triggers, retry settings, account, stored password, signing key and installed release script. The repair does not publish an APK. New installs use the same launcher.

The launcher starts Node without a console, waits for it to finish and passes its exit code to Task Scheduler. The process remains visible in Task Manager. After the next scheduled check, use `.\automation\Install.ps1 -Check` to inspect status.txt. A successful run has LastTaskResult 0. Launcher codes 2, 3 and 4 indicate a missing Node executable, missing release.mjs or a launch error respectively.

## Run history

Update the installed copy with `.\Install.ps1 -UseMain` from this folder after pulling the changes. The preflight does not count as a scheduled run. The update starts one check and preserves the task settings. If you have not installed the windowless launcher yet, use `.\Install.ps1 -RepairTask` before updating.

Double-click View-Publisher-Log.cmd to see the last 20 runs and the current schedule. PowerShell alternatives from the repository root include:

```powershell
.\automation\Install.ps1 -Check -Count 50
.\automation\Install.ps1 -SignedOnly -Count 10
```

Started, Signed, Published and Next use local time. Next is the scheduler's next trigger at the end of the check, when available. The live schedule appears at the top. The last status.txt line retains its UTC timestamp. Build is the candidate, Signed means the PC verified its signature, and Published means GitHub confirmed the public release and matching digest. SourceRun is the GitHub Actions run ID. A signed build can still fail to publish.

Monthly runs-YYYY-MM.jsonl files live under %LOCALAPPDATA%\HelloMeAndroid-Publisher. Each run has a unique ID and appends checkpoints at start, verified signing, verified publication and finish. The viewer combines them. No history is reconstructed before installation. A missing finish can indicate interruption. Failures before Node starts appear only in Task Scheduler. Files stay local until deleted. Logging is best effort and does not gate publication.
