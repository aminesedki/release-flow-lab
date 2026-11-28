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
story.extend([Spacer(1,30*mm),Paragraph("Release Flow Handbook",styles["CoverTitle"]),Paragraph("Git strategy, Cloud Build deployments, QA tags and manual releases",styles["CoverSub"]),Spacer(1,10*mm),Paragraph("aminesedki/release-flow-lab",styles["CoverSub"]),Paragraph("FastAPI on Cloud Run | Updated November 2026",styles["CoverSub"]),Spacer(1,22*mm)])
p("This manual explains how changes move from any developer branch through dv and QA, how a human-controlled stable release tag is generated, how production rollbacks work, and how to operate the Terraform stacks.")

# 1
h1("1. Release path")
p("The development environment is a shared preview: any branch or tag push can deploy to dv. QA accepts only candidate tags whose commit is reachable from rc/qa or main. Production accepts stable numeric SemVer tags only (no v prefix) and is currently waiting for its billing link.")
code(["any branch or tag -> dv", "candidate tag X.Y.Z-rc.N from rc/qa or main -> qa", "QA passes + candidate promoted to main", "manual Release tag generator -> stable tag X.Y.Z -> pd"])
table(["Env","Project","Trigger"],[["dv","aminesedki-rf2-dv","any branch push or tag"],["qa","aminesedki-rf2-qa","X.Y.Z-rc.N tag; commit must descend from rc/qa or main"],["pd","aminesedki-rf2-pd","stable X.Y.Z tag only; billing pending"]],[18*mm,56*mm,95*mm])

# 2
h1("2. Branch rules and PRs")
table(["PR target","Allowed source"],[["rc/dv","feat/*, fix/*, docs/*, chore/*, refactor/*, perf/*, ci/*, test/*, build/*, dependabot/*"],["rc/qa","rc/dv only"],["main","rc/qa or hotfix/*"]],[35*mm,134*mm])
bullets(["PR checks: branch-policy, pr-title and tests.","Protected branches require a PR and one approval; stale approvals are dismissed. Force pushes/deletion are blocked.","Use Conventional Commit titles, e.g. feat(api): add greeting endpoint.","A tag is a ref to a commit, not to a branch. QA verifies the tagged commit is reachable from rc/qa or main."])

# 3
h1("3. Develop and deploy")
h2("Preview any work branch in dv")
code(["git switch -c feat/<ticket>-<desc> origin/rc/dv","git add . && git commit -m 'feat(scope): summary'","git push -u origin feat/<ticket>-<desc>","# Cloud Build deploys the branch to dv; then open a PR into rc/dv"])
h2("Deploy a candidate to QA")
code(["# choose a commit on rc/qa or main, then tag it with no v prefix","git tag -a 1.4.0-rc.1 <commit-sha> -m 'QA candidate 1.4.0-rc.1'","git push origin 1.4.0-rc.1"])
p("The QA trigger validates the candidate tag's ancestry, builds that source and deploys it to qa. The same tag is also previewed in dv because dv watches all tags.")

# 4
h1("4. Manual stable release tag")
p("After the QA candidate passes, promote its commit through the allowed PR chain into main. Then manually run the Release tag generator workflow from the Actions tab on main.")
code(["Workflow: Release tag generator","Input candidate tag: 1.4.0-rc.1","Optional version override: 1.4.0 (no v prefix)"])
bullets(["The workflow verifies the candidate exists, is reachable from main and has a successful QA Cloud Build check.","It calculates the next stable version from existing tags and Conventional Commits (breaking -> major, feat -> minor, otherwise patch).","It creates the stable tag X.Y.Z on the QA-tested commit and creates a GitHub Release. The workflow is manual; it never tags automatically.","Stable tags trigger pd when its billing link is enabled. A stable tag also triggers dv; it does not trigger QA."])
p("Stable tags have no v prefix: 1.4.0. Candidate tags have the suffix -rc.N: 1.4.0-rc.1. Historical v-prefixed tags are still recognized when finding the latest existing version.")

# 5
h1("5. Hotfix, rollback and versions")
h2("Hotfix")
code(["git switch -c hotfix/<ticket>-<desc> origin/main","# fix + tests; open PR hotfix/* -> main","# after merge, manually run Release tag generator after QA validation"])
p("A fix-only release normally bumps PATCH. If unreleased feat commits exist since the previous stable tag, SemVer may bump MINOR instead.")
h2("Rollback")
code(["./scripts/rollback.sh dv 1.3.0","./scripts/rollback.sh qa 1.3.0","# pd can be used when billing is enabled"])
p("Images are tagged by short SHA and stable version. APP_VERSION is baked into the image; redeploying a previous app:X.Y.Z image reports that version. Terraform ignores the image field because Cloud Build owns deployments.")
h2("Local full release utility")
code(["./scripts/release.sh --dry-run","./scripts/release.sh"])
p("This local tool also updates CHANGELOG.md, pyproject.toml and uv.lock. The Actions Release tag generator is the QA-gated, manual tag-only release path.")

# 6
h1("6. GitHub and Cloud Build visibility")
bullets(["Cloud Build executes in aminesedki-rf2-devops; build SAs deploy cross-project into environment projects.","Each build appears as a native GitHub check with status, timing, build log output and Cloud Build console link (include_build_logs).","The GCP-DEPLOY Actions workflow mirrors check-run start/completion into GitHub Deployments with the service URL and log link.","QA candidate failures show on the tag commit with the validator/build log.","Build logs are stored in the devops project's cloudbuild-logs bucket (30-day retention)."])

# 7
h1("7. Terraform layout")
table(["Stack","Owns","State"],[["infra/devops","Cloud Build triggers/SAs, cross-project IAM, env registries, logs, monitoring","gs://aminesedki-rf2-devops-tfstate/devops"],["infra/app","Cloud Run API/service, runtime SA, public invoker per env","gs://aminesedki-rf2-devops-tfstate/app/<env>"]],[35*mm,92*mm,48*mm])
code(["# app, one environment at a time","cd infra/app","terraform init -reconfigure -backend-config=envs/dv/backend.tf","terraform plan -var-file=envs/dv/terraform.tfvars","terraform apply -var-file=envs/dv/terraform.tfvars","","# devops, one state for all configured environments","cd infra/devops","terraform init -reconfigure","terraform plan -var-file=terraform.tfvars","terraform apply -var-file=terraform.tfvars"])
p("pd is defined in configuration but omitted from active devops tfvars until billing is linked. The current active environments are dv and qa.")

# 8
h1("8. Monitoring and security")
bullets(["Uptime checks call /health every 60 seconds from three regions; email alerts fire after five minutes of failures.","Artifact Analysis scanning is enabled for pushed images.","GitHub Actions are pinned to commit SHAs.","Terraform fmt/validate run on infrastructure PRs; plans/applies require an operator's GCP credentials.","Cloud Run is public in this lab; add authentication or a gateway if it should not be publicly reachable."])

# 9
h1("9. Troubleshooting")
table(["Symptom","Check"],[["QA tag rejected","Candidate must be X.Y.Z-rc.N and point to a commit reachable from rc/qa or main."],["branch-policy failed","Open PR only from the allowed source branch for that target."],["uv.lock mismatch","Run uv lock and commit uv.lock with pyproject.toml."],["Cloud Build check red","Open the attached Cloud Build log; fix forward with a new commit."],["Registry push 404","Use <region>-docker.pkg.dev/<project>/<repo>; hostname is region-based."],["pd cannot deploy","Check pd project billing and that it is included in infra/devops/terraform.tfvars."]],[53*mm,122*mm])

doc=SimpleDocTemplate(OUT,pagesize=A4,rightMargin=18*mm,leftMargin=18*mm,topMargin=18*mm,bottomMargin=18*mm,title="Release Flow Handbook",author="release-flow-lab")
def page(canvas,doc):
    canvas.saveState()
    if doc.page>1:
        w,h=A4; canvas.setStrokeColor(LINE); canvas.line(18*mm,14*mm,w-18*mm,14*mm); canvas.setFont("Helvetica",8); canvas.setFillColor(MUTED); canvas.drawString(18*mm,9*mm,"release-flow-lab | Release Flow Handbook"); canvas.drawRightString(w-18*mm,9*mm,f"Page {doc.page}")
    canvas.restoreState()
doc.build(story,onFirstPage=page,onLaterPages=page)
print(OUT)
