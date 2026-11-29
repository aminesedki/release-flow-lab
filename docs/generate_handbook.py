#!/usr/bin/env python3
"""Generate RELEASE_HANDBOOK.pdf (requires reportlab)."""
from xml.sax.saxutils import escape
from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
from reportlab.lib.units import mm
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, PageBreak, Table, TableStyle, Preformatted, ListFlowable, ListItem

OUT = "docs/RELEASE_HANDBOOK.pdf"
BLUE = colors.HexColor("#174A8B")
INK = colors.HexColor("#202938")
MUTED = colors.HexColor("#64748B")
LINE = colors.HexColor("#CBD5E1")
styles = getSampleStyleSheet()
styles.add(ParagraphStyle(name="CoverTitle", parent=styles["Title"], fontName="Helvetica-Bold", fontSize=27, leading=34, textColor=BLUE, alignment=TA_CENTER, spaceAfter=10))
styles.add(ParagraphStyle(name="CoverSub", parent=styles["Normal"], fontSize=13, leading=19, textColor=INK, alignment=TA_CENTER, spaceAfter=7))
styles.add(ParagraphStyle(name="H1x", parent=styles["Heading1"], fontName="Helvetica-Bold", fontSize=18, leading=23, textColor=BLUE, spaceBefore=4, spaceAfter=9, keepWithNext=True))
styles.add(ParagraphStyle(name="H2x", parent=styles["Heading2"], fontName="Helvetica-Bold", fontSize=12, leading=15, textColor=INK, spaceBefore=9, spaceAfter=4, keepWithNext=True))
styles.add(ParagraphStyle(name="Bodyx", parent=styles["BodyText"], fontName="Helvetica", fontSize=9.5, leading=14, textColor=INK, spaceAfter=6))
styles.add(ParagraphStyle(name="Cellx", parent=styles["BodyText"], fontName="Helvetica", fontSize=8.2, leading=10.5, textColor=INK))
styles.add(ParagraphStyle(name="HeadCell", parent=styles["BodyText"], fontName="Helvetica-Bold", fontSize=8.3, leading=10, textColor=colors.white))
styles.add(ParagraphStyle(name="CodeBox", fontName="Courier", fontSize=8.2, leading=11, textColor=INK, backColor=colors.HexColor("#F1F5F9"), borderColor=LINE, borderWidth=.5, borderPadding=7, spaceBefore=2, spaceAfter=7))
styles.add(ParagraphStyle(name="Bulletx", parent=styles["BodyText"], fontName="Helvetica", fontSize=9.2, leading=13, textColor=INK, leftIndent=8, spaceAfter=3))
story=[]
def p(s): story.append(Paragraph(escape(s), styles["Bodyx"]))
def h1(s): story.append(PageBreak()); story.append(Paragraph(escape(s), styles["H1x"]))
def h2(s): story.append(Paragraph(escape(s), styles["H2x"]))
def code(lines): story.append(Preformatted("\n".join(lines), styles["CodeBox"], maxLineLength=86))
def bullets(items):
    story.append(ListFlowable([ListItem(Paragraph(escape(x),styles["Bulletx"])) for x in items], bulletType="bullet", leftIndent=14, bulletFontSize=6, bulletColor=BLUE, spaceAfter=5))
def table(headers, rows, widths):
    data=[[Paragraph(escape(x),styles["HeadCell"]) for x in headers]]
    data += [[Paragraph(escape(str(x)),styles["Cellx"]) for x in r] for r in rows]
    t=Table(data,colWidths=widths,repeatRows=1,hAlign="LEFT")
    t.setStyle(TableStyle([("BACKGROUND",(0,0),(-1,0),BLUE),("GRID",(0,0),(-1,-1),.4,LINE),("VALIGN",(0,0),(-1,-1),"TOP"),("LEFTPADDING",(0,0),(-1,-1),6),("RIGHTPADDING",(0,0),(-1,-1),6),("TOPPADDING",(0,0),(-1,-1),5),("BOTTOMPADDING",(0,0),(-1,-1),5),("ROWBACKGROUNDS",(0,1),(-1,-1),[colors.white,colors.HexColor("#F7F9FC")])]))
    story.extend([t,Spacer(1,6)])
def footer(canvas,doc):
    if doc.page==1: return
    canvas.saveState(); w,h=A4; canvas.setStrokeColor(LINE); canvas.line(18*mm,14*mm,w-18*mm,14*mm); canvas.setFont("Helvetica",8); canvas.setFillColor(MUTED); canvas.drawString(18*mm,9*mm,"release-flow-lab | Handbook"); canvas.drawRightString(w-18*mm,9*mm,f"Page {doc.page}"); canvas.restoreState()

# Cover
story.extend([Spacer(1,30*mm),Paragraph("Release Flow Handbook",styles["CoverTitle"]),Paragraph("Git strategy, manual promotion and releases with GCP-DEPLOY and Cloud Build",styles["CoverSub"]),Spacer(1,10*mm),Paragraph("aminesedki/release-flow-lab",styles["CoverSub"]),Paragraph("FastAPI on Cloud Run | Updated November 2026",styles["CoverSub"]),Spacer(1,22*mm)])
p("This manual explains how changes move from work branches through dv and QA to a tested release tag and production, how hotfixes and rollbacks work, and how the CI and Terraform stacks are operated. Every step after a PR merge is a manual GCP-DEPLOY run executed by Cloud Build.")

# 1
h1("1. Release path")
p("Work merges into rc/dv by PR and is deployed to dv automatically. Everything after that is manual: promoting rc/dv to QA, tagging the QA-tested commit, and deploying that tag to production with an approval. History stays linear (main is contained in rc/qa, rc/qa in rc/dv); branches only ever fast-forward.")
code(["feat/*, fix/* ...  --(PR, manual merge)-->       rc/dv  -> dv (auto)","rc/dv   --(GCP-DEPLOY deploy-qa)-->                rc/qa  -> qa","rc/qa   --(GCP-DEPLOY release)-->                  tag X.Y.Z on the QA-tested commit","X.Y.Z   --(GCP-DEPLOY deploy-pd, approval)-->      pd, then main fast-forwards to the tag"])
table(["Env","Project","Deployed by"],[["dv","aminesedki-rf2-dv","every branch/tag push, or GCP-DEPLOY deploy-dv"],["qa","aminesedki-rf2-qa","GCP-DEPLOY deploy-qa (rc/qa, fast-forwarded from rc/dv)"],["pd","aminesedki-rf2-pd","GCP-DEPLOY deploy-pd with a QA-tested stable tag, after approval (billing pending)"]],[18*mm,46*mm,105*mm])

# 2
h1("2. GCP-DEPLOY")
p("GCP-DEPLOY (Actions tab) is the single manual entry point. Its GitHub job authenticates with Workload Identity Federation (no keys or secrets), starts a manual Cloud Build trigger in aminesedki-rf2-devops, waits for it and publishes the build log and a run summary; every check, git operation (fast-forwards, tags, releases) and deploy runs in Cloud Build.")
table(["action","ref","Cloud Build does"],[["deploy-dv","any branch/tag (default rc/dv)","deploy that ref to dv"],["deploy-qa","rc/dv (default)","fast-forward rc/qa to rc/dv, deploy rc/qa to qa"],["deploy-qa","rc/qa","redeploy rc/qa as is (after a hotfix)"],["release","optional X.Y.Z","tag the current rc/qa commit X.Y.Z + GitHub Release"],["deploy-pd","X.Y.Z","wait for approval, deploy the QA-tested image (by digest) to pd, fast-forward main"]],[24*mm,48*mm,97*mm])
h2("Run it from main")
p("Use workflow from must be main: GCP only accepts GCP-DEPLOY as defined on main, and the builds run the gate scripts of main. The ref input still picks the app code to deploy. Pipeline changes take effect once they reach main (after QA, release and deploy-pd). Each trigger fixes its mode, projects and images; a run only chooses the ref.")
h2("Gates")
bullets(["deploy-qa refuses when rc/qa has commits that are not in rc/dv (hotfix not back-merged): no merge, no force push.","release requires a successful deploy/qa commit status on the rc/qa commit: that exact commit was deployed to QA and passed the smoke test.","deploy-pd requires a stable tag whose commit passed QA and that main can fast-forward to; the build waits for approval.","Every deploy ends with a smoke test (/health + /version) and a deploy/<env> commit status with duration and build-log link."])
h2("CLI equivalents")
code(["gh workflow run GCP-DEPLOY --ref main -f action=deploy-dv -f ref=feat/my-change","gh workflow run GCP-DEPLOY --ref main -f action=deploy-qa -f ref=rc/dv","gh workflow run GCP-DEPLOY --ref main -f action=release              # or -f ref=2.0.0","gh workflow run GCP-DEPLOY --ref main -f action=deploy-pd -f ref=1.5.0","gcloud builds approve <build-id> --project aminesedki-rf2-devops --region europe-west9"])

# 3
h1("3. Branch rules and PRs")
table(["PR target","Allowed source"],[["rc/dv","feat/*, fix/*, docs/*, chore/*, refactor/*, perf/*, ci/*, test/*, build/*, dependabot/*, rc/qa (back-merge)"],["rc/qa","hotfix/* only"],["main","no PRs: fast-forwarded by deploy-pd"]],[35*mm,134*mm])
bullets(["main is the default branch (pick rc/dv as PR base). Protected branches require a PR, one approval and the Cloud Build check ci-pr-release-flow-lab; force pushes and deletion are blocked.","Use Conventional Commit titles, e.g. feat(api): add greeting endpoint. The title is read when the check runs: after a title-only edit, re-run it.","rc/qa and main are moved by Cloud Build with fast-forward pushes only."])
h2("Develop")
code(["git switch -c feat/<ticket>-<desc> origin/rc/dv","git commit -m 'feat(scope): summary' && git push -u origin HEAD","# dv auto-deploys the branch; open a PR into rc/dv and merge it"])

# 4
h1("4. Versions and releases")
p("Stable tags are MAJOR.MINOR.PATCH with no v prefix (legacy v tags are still read). The release build computes the next version from Conventional Commits since the last stable tag: breaking (! or BREAKING CHANGE) bumps MAJOR, feat bumps MINOR, anything else bumps PATCH. An X.Y.Z ref overrides it.")
bullets(["The release build refuses if QA has not passed on the rc/qa commit, if nothing changed since the last tag, or if the tag exists.","It creates an annotated tag and a GitHub Release with generated notes. Release tags cannot be deleted.","/version reports 0.0.0-dev.<sha> (dv pushes), the ref name (deploy-dv), 0.0.0-qa.<sha> (qa) and X.Y.Z (pd)."])

# 5
h1("5. Hotfix and rollback")
h2("Hotfix")
code(["git switch -c hotfix/<ticket>-<desc> origin/rc/qa","# fix + tests; PR hotfix/* -> rc/qa, merge","gh workflow run GCP-DEPLOY --ref main -f action=deploy-qa -f ref=rc/qa","gh workflow run GCP-DEPLOY --ref main -f action=release","gh workflow run GCP-DEPLOY --ref main -f action=deploy-pd -f ref=<new X.Y.Z>","# then PR rc/qa -> rc/dv with a merge commit (not squash)"])
p("The back-merge keeps rc/qa contained in rc/dv, so the next deploy-qa can fast-forward again.")
h2("Rollback")
code(["./scripts/rollback.sh pd 1.4.0","./scripts/rollback.sh qa 1.4.0"])
p("Build once: the release step tags the QA-tested image app:X.Y.Z and pd deploys that exact image by digest, with APP_VERSION=X.Y.Z set on the revision. rollback.sh redeploys a release image by digest the same way. main cannot move backwards: production rollbacks use rollback.sh, not deploy-pd. Terraform ignores the image field because Cloud Build owns deployments.")

# 6
h1("6. CI and visibility")
table(["Trigger","When","Runs"],[["ci-pr-release-flow-lab","every PR push","branch policy, PR title, pytest, terraform fmt/validate"],["ci-push-release-flow-lab","push to rc/dv, rc/qa, main","pytest, terraform fmt/validate"],["deploy-/release-release-flow-lab-dv","every branch / tag push","build + deploy to dv"],["manual-release-flow-lab-<env>","GCP-DEPLOY deploy-*","gates, build, deploy, smoke, status"],["release-tag-release-flow-lab","GCP-DEPLOY release","QA gate, tag, GitHub Release"]],[52*mm,42*mm,75*mm])
bullets(["Nothing runs on GitHub runners except GCP-DEPLOY, which starts and follows Cloud Build (run summary with status, duration, version, steps and log tail).","Automatic builds appear as native GitHub check runs with logs and a console link; GCP-DEPLOY builds post a deploy/<env> commit status.","Build logs are stored in the devops project's cloudbuild-logs bucket.","Builds use the github-token Secret Manager secret (admin token) to clone, fast-forward, tag and post statuses."])

# 7
h1("7. Terraform layout")
table(["Stack","Owns","State"],[["infra/devops","Cloud Build triggers/SAs, WIF pool for GitHub, cross-project IAM, env registries, logs, monitoring","gs://aminesedki-rf2-devops-tfstate/devops"],["infra/app","Cloud Run API/service, runtime SA, public invoker per env","gs://aminesedki-rf2-devops-tfstate/app/<env>"]],[35*mm,92*mm,48*mm])
code(["# app, one environment at a time","cd infra/app","terraform init -reconfigure -backend-config=envs/dv/backend.tf","terraform plan -var-file=envs/dv/terraform.tfvars","terraform apply -var-file=envs/dv/terraform.tfvars","","# devops, one state for all configured environments","cd infra/devops","terraform init -reconfigure","terraform plan -var-file=terraform.tfvars","terraform apply -var-file=terraform.tfvars"])
p("Each environment's manual_mode (any, promote, release) and approval flag in infra/devops/terraform.tfvars define what its GCP-DEPLOY build does. pd is commented out until billing is linked; the active environments are dv and qa.")

# 8
h1("8. Monitoring and security")
bullets(["Uptime checks call /health every 60 seconds from three regions; email alerts fire after five minutes of failures.","Artifact Analysis scanning is enabled for pushed images.","GitHub Actions authenticates with Workload Identity Federation restricted to the GCP-DEPLOY workflow; no keys or stored secrets.","The release and CI service accounts have no deploy permissions; each environment has its own build SA.","Cloud Run is public in this lab; add authentication or a gateway if it should not be publicly reachable."])

# 9
h1("9. Troubleshooting")
table(["Symptom","Check"],[["deploy-qa: rc/qa has commits not in rc/dv","Back-merge rc/qa into rc/dv with a merge commit, then retry."],["release: no successful deploy/qa status","Run deploy-qa (or deploy-qa ref=rc/qa) and wait for it to pass."],["deploy-pd: main cannot fast-forward","main has commits outside the tag; investigate before releasing."],["deploy-pd build waiting","Approve it in the Cloud Build console or with gcloud builds approve."],["CI check red","Open the attached Cloud Build log; title check: re-run after editing the PR title."],["Registry push 404","Use <region>-docker.pkg.dev/<project>/<repo>; hostname is region-based."],["pd cannot deploy","Check pd billing and that pd is in infra/devops/terraform.tfvars."]],[60*mm,115*mm])

doc=SimpleDocTemplate(OUT,pagesize=A4,rightMargin=18*mm,leftMargin=18*mm,topMargin=18*mm,bottomMargin=18*mm,title="Release Flow Handbook",author="release-flow-lab")
def page(canvas,doc):
    canvas.saveState()
    if doc.page>1:
        w,h=A4; canvas.setStrokeColor(LINE); canvas.line(18*mm,14*mm,w-18*mm,14*mm); canvas.setFont("Helvetica",8); canvas.setFillColor(MUTED); canvas.drawString(18*mm,9*mm,"release-flow-lab | Release Flow Handbook"); canvas.drawRightString(w-18*mm,9*mm,f"Page {doc.page}")
    canvas.restoreState()
doc.build(story,onFirstPage=page,onLaterPages=page)
print(OUT)
