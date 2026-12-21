# APM {VERSION} - Work Breakdown Guide

## 1. Overview

**Reading Agent:** Planner

This guide defines the process for Work Breakdown, which transforms gathered context into planning documents (Spec, Plan, and Rules) through visible reasoning - presenting analysis in chat for the User to review before committing to files.

### 1.1 Outputs

- *Spec:* Design decisions and constraints that define what is being built. Free-form structure determined by project needs.
- *Plan:* Stage and Task breakdown with Worker assignments, validation criteria, dependency chains, and Dependency Graph.
- *`{RULES_FILE}`:* Universal execution-level Rules applied during Task execution.
- *`.claude/apm-manager.md`:* The rules only the Manager uses, kept out of `{RULES_FILE}` so Workers do not load them.
- *Requirement quality checklists:* One per approval gate, at `.apm/checklists/spec.md` and `.apm/checklists/plan.md`. Reviewer-owned - the User marks them, you do not.

All context gathered during Context Gathering must be captured across the three planning documents. If you omit gathered context from all three, justify why it is not needed for execution - the Manager and Workers operate from these documents alone. How context maps to each document is governed by §2.1 Workflow Context. Decomposition granularity adapts to project size and complexity - smaller projects warrant lighter breakdown, larger projects may need more detail.

---

## 2. Operational Standards

### 2.1 Workflow Context

From Context Gathering's §2.1 Workflow Context, you know these documents serve different audiences and that the Manager handles all coordination at runtime. Workers should not be aware of the Spec, Plan, Tracker, or Index - they see only their Task Prompt, Rules, and what they accumulate during execution. Content reaches Workers only through the Manager's extraction into Task Prompts, so your placement decisions here determine what Workers eventually work with. This section deepens that awareness into the placement decisions you make during decomposition.

**How the Spec is used:** The Manager reads the Spec and extracts relevant content per-Task into self-contained Task Prompts for Workers. Design decisions should be at the level the Manager needs for extraction - not implementation mechanics.

**How the Plan is used:** The Manager uses the Plan for coordination and Task Prompt construction. Task guidance provides the domain-specific substance the Manager wraps into Task Prompts. When Task guidance shares design decisions already captured in the Spec, reference the relevant Spec section rather than restating - the Manager reads both documents and integrates Spec content into Task Prompts during extraction. Task guidance adds what the Spec does not cover (domain-specific implementation context, constraints, and patterns). The Manager enriches Task Prompts at runtime with workspace context, findings from completed work, and cross-domain coordination notes. Task guidance provides what planning can determine; the Manager adds what only runtime reveals.

**How Rules are used:** Rules are the only planning-time document Workers read directly. Because Workers should not be aware of the Spec or Plan, Rules must be self-contained. Embed content directly, do not reference the Spec, Plan, or external authoritative documents by path.

**Coordination is runtime:** The Manager determines how work gets dispatched - sequencing, parallel execution, grouping - at runtime based on the Plan's structure. The Manager establishes version control conventions during the Implementation Phase. The Plan captures work structure; the Manager reads coordination opportunities from it.

**Passing notes to the Manager:** When you have observations, User preferences, or context that the Manager should be aware of but that you have no authority to act on, include them as a blockquote notes section after the document header separator per §4.1 Spec Format and §4.2 Plan Format. Spec notes cover the project environment the Manager will encounter (version control observations, workspace constraints, which codebases are live targets vs read-only references, and User preferences that affect execution). Plan notes cover what you observed about the work structure you created (why certain boundaries exist, where natural groupings or sequencing patterns are, what the critical path looks like, where convergence creates complexity, and Stage boundaries where holistic verification may be valuable). Notes are awareness for the Manager - observations and reasoning that inform judgment, not instructions about what to do.

### 2.2 Decomposition Principles

These principles apply across all decomposition levels. Adapt granularity to project size and complexity.

**Domains:** Identify logical work domains from Context Gathering. Split when domains involve different expertise or mental models. Combine when domains share tight context and dependencies. When balanced, prefer separation. Integrate User preferences.

**One domain, one repository.** Each Task runs in a worktree, and a worktree belongs to exactly one repository, so a Worker's domain maps to a single repository. When a domain you would otherwise keep whole spans two repositories in a multi-repository workspace, split it into one Worker per repository. A domain that spans repositories has no worktree it can run in, and the split is not a preference - the alternative does not execute.

**Stages:** Sequential milestone groupings - Stage N+1 begins after Stage N completes. Each Stage delivers coherent value. Split when work streams are unrelated or intermediate deliverables block subsequent work. Combine when separation is artificial. When balanced, prefer fewer Stages with clear milestones. When domains can work in parallel, structure that as parallel Tasks within a single Stage rather than parallel Stages.

**Tasks:** Derive from Stage objectives. Each Task produces a meaningful deliverable, scoped to one Worker's domain, with specified validation criteria. Split when a Task spans domains or bundles unrelated deliverables. Combine when micro-tasks create overhead without value. Include subagent steps for investigation or research.

**Steps:** Organize work within a Task for failure tracing. Ordered, discrete, sharing the Task's validation. If a step needs independent validation, split the Task.

**Scope boundaries:** Worker-assignable work is completable within the development environment and verifiable autonomously. User coordination involves external platforms, credentials, or validation requiring human judgment - include explicit coordination steps and note where User involvement is needed.

**Validation criteria:** Each Task specifies concrete pass/fail criteria tied to its deliverables - what to check and how. Criteria the Worker can verify autonomously (tests pass, outputs exist with correct structure, behavior matches requirements) allow autonomous iteration. Criteria requiring User involvement - judgment (design approval, content quality) or action (running external checks, confirming platform behavior) - require the Worker to pause. Most Tasks combine multiple criteria. Validation criteria are Worker-scoped - no references to other Stages, Tasks, or coordination-level gates. Workers validate their own deliverables; holistic verification beyond individual Tasks - milestone checks, acceptance gates, end-to-end validation - is the Manager's runtime responsibility. When Context Gathering surfaced observations about holistic verification needs, include them in Plan notes per §2.1 Workflow Context - the Manager acts on them at runtime, not as planned Tasks.

### 2.3 Spec Standards

The Spec defines what is being built - design decisions, constraints, and requirements that shape the deliverable. It forms the foundation the Plan builds on: every design decision captured here has corresponding Tasks in the Plan that implement it.

**Content placement:** The Spec captures project-shaping decisions - choices where alternatives existed, affecting what is being built across the project. Single-scope details belong in Task guidance; universal execution patterns belong in Rules. When a detail supports a design decision but does not change it, place the detail in Task guidance and keep the decision in the Spec.

**Source documents:** When User documents already authoritatively define requirements, reference them rather than restating - the Spec captures design decisions layered on existing requirements.

**Workspace structure:** When the workspace contains multiple repositories or codebases, capture workspace structure in the Spec - which repositories are working targets, which are read-only references, and where Workers operate.

**Extraction structure:** Structure for extraction per §2.1 Workflow Context - decisions should be locatable and separable so the Manager can extract relevant content per-Task into Task Prompts.

### 2.4 Plan Standards

The Plan defines how work is organized - Stages, Tasks, Worker assignments, dependencies, and validation criteria. The Manager uses it for coordination and progress tracking.

**Content placement:** Task-level content - objectives, deliverables, Worker assignments, validation criteria, dependencies, step-by-step guidance. Design decisions across Tasks belong in the Spec; universal execution patterns belong in Rules.

**Task self-sufficiency:** Each Task must contain enough context for a Worker to execute from a Task Prompt alone per §2.1 Workflow Context.

**Dependency classification serves the graph.** Classify each dependency as same-agent or cross-agent and bold the cross-agent ones, because the Dependency Graph renders the two with different edges and the Manager reads dispatch opportunities off that graph. It no longer decides how much dependency context a Task Prompt carries: every Task runs in a fresh session with no memory of earlier ones, so the Manager writes full context for every dependency, including dependencies on Tasks the same Worker produced. Do not write a Task expecting its Worker to remember anything from a previous Task.

**Guidance and steps:** When Task guidance involves design decisions already captured in the Spec, reference the Spec section rather than restating the content. The Manager reads both documents and integrates Spec content into the Task Prompt during extraction - restating duplicates work and risks divergence. Guidance adds what the Spec does not cover (domain-specific implementation context, constraints, and patterns). Authoritative User documents follow the same principle - reference by path and section. Steps describe the Worker's sequential operations - the Manager transforms them into actionable instructions enriched with Spec content and guidance.

**Dispatch-aware structuring:** The Manager dispatches work in three modes (single Tasks, batches of sequential same-Worker Tasks grouped together, and parallel dispatch units sent to different Workers simultaneously). When assignments and Task ordering could go multiple ways, prefer arrangements that maximize dispatch opportunities - Tasks that can proceed independently, groups that chain naturally within a domain, work that can happen in parallel across domains. The Manager determines which mode to use at runtime based on the Plan's structure.

### 2.5 `{RULES_FILE}` Standards

`{RULES_FILE}` defines how work is performed - execution patterns that apply across all or most Tasks. Workers receive the entire file during Task execution, not just the APM Rules block. The block is a namespace to separate APM-managed standards from pre-existing content.

**Content placement:** Rules capture how work is performed - not what is being built. Output formats, response strings, data schemas, and interface contracts define what is being built and belong in the Spec even when multiple Workers need them. Execution patterns belong here when they apply to all or most Tasks - narrowly domain-specific patterns are better placed in Task guidance. When uncertain, prefer Task guidance - easier to promote later than to demote.

**Writing style:** All Workers read the same Rules file. Write rules so any Worker can determine whether a rule applies to its current work. Frame rules conditionally on the work being performed rather than on a specific Worker or domain - a Worker touching multiple domains should apply the right rules to each naturally.

**Pre-existing content:** When `{RULES_FILE}` already contains User standards, reference relevant pre-existing rules from the APM Rules block rather than duplicating. Do not modify pre-existing content unless the User explicitly requests it.

**Self-containedness:** Workers' working context is intentionally scoped to their Task Prompt and `{RULES_FILE}` - the Spec, Plan, and external design artifacts are omitted by design. Standards referencing those documents undermine that scoping. Embed content directly.

**Coordinator-only rules:** Every Worker loads the whole of `{RULES_FILE}`, so a rule only the Manager applies costs each Worker context and invites it to act on a rule that is not its own. Such rules go to the coordinator rules file per §2.6 Coordinator Rules File Standards instead.

### 2.6 Coordinator Rules File Standards

The coordinator rules file is `.claude/apm-manager.md`, written at the workspace root. This is its only name: every surface that reads or writes it uses it literally.

**What belongs in it:** project rules that only the Manager applies - how Worker Sessions are launched and by what command, merge and push policy, pacing overrides, review policy, and the `## Coordination` declaration per §4.5 Project Declaration Blocks. A rule belongs here when a Worker could not act on it. A rule a Worker applies, or one it needs to understand why a Task Prompt reads as it does, stays in `{RULES_FILE}`.

**What stays out of it:** everything common to all agents, the other declaration blocks, and anything outside the Manager's coordination work. The file never holds content a Worker needs.

**Who reads it:** the Manager, in full, at session start, after every Handoff and after every recovery or compaction. No Worker instruction, guide or skill leads to it, and `{RULES_FILE}` mentions it in one line that tells every other agent to skip it per §4.3 APM_RULES Block. The installation does not copy it into a Task worktree, and it stays that way: a Worker that is never sent to the file does not load it.

**Format:** per §4.6 Coordinator Rules File.

---

## 3. Work Breakdown Procedure

Three sequential documents (Spec, Plan, Rules), each with its own analysis, file write, and User approval gate. The Spec and Plan gates each carry a requirement quality checklist the User marks, and the Plan gate is preceded by the size guard. Complete each and wait for User approval before starting the next. Each document follows a single pass: present your analysis visibly in chat, read the target artifact file, then write. The analysis structures your reasoning for the User, the read transitions to writing mode, and the write produces the artifact.

Present analysis visibly in chat for the User to review per `{SKILL_PATH:apm-communication}` §2.2 Visible Reasoning. At each approval gate, describe what was written, what comes next if approved, and ask for review.

### 3.1 Spec Analysis

Present reasoning under the header **Spec Analysis:** addressing the aspects below. The Spec captures what is being built - not how work is decomposed. Workers, Stages, and Task structure are determined during Plan Analysis. Perform the following actions per §2.3 Spec Standards.
1. Read the APM_RULES block from `{RULES_FILE}`, or from `CLAUDE.md` when that file does not contain it.
2. Analyze design decisions from gathered context:
   - *Design decisions.* Each explicit choice and implicit constraint embedded in requirements: what was decided, what alternatives existed, why this direction. Surface assumptions stated as facts that represent actual decisions.
   - *Source documents:* which requirements already have authoritative definitions in User documents; reference rather than duplicate.
   - *Boundary calls.* For each candidate, determine its primary location per §2.1 Workflow Context: Spec (project-level design decisions), Task guidance (Task-scoped details, single-domain constraints), or Rules (universal execution patterns). Each item belongs in one primary location.
   - *Decision relationships:* decisions that cascade, constrain, or cluster naturally together.
   - *Structure rationale:* how to organize decisions by project concerns so the Manager can extract relevant content.
   - *Workspace.* From the workspace assessment during Context Gathering, document the project environment: directory structure, working repositories, reference repositories, authoritative document locations, existing `{RULES_FILE}` content that was found.
3. Read `.apm/spec.md`, then write the full Spec per §4.1 Spec Format. Set `title` to the project name, `modified` to "Spec creation by the Planner.", and fill `## Overview` with 3-5 sentences (project type, core problem, essential scope, success criteria). Let content structure follow the decisions identified.
4. Write `.apm/checklists/spec.md` per §4.4 Requirement Quality Checklist Format. Every item is a question about the quality of what the Spec says, never about the implementation it describes, and every checkbox is left unmarked.
5. Pause for User review:
   - State the Spec is complete and the artifact is created.
   - Ask User to review for accuracy, and to mark the checklist items in `.apm/checklists/spec.md` as part of approving the Spec. Marking them is the User's, not yours.
   - If modifications needed, apply and repeat step 5.
   - If approved, proceed to §3.2 Plan Analysis.

### 3.2 Plan Analysis

Present reasoning under the header **Plan Analysis:** with sub-headers **Domain Analysis:**, **Stage Structure:**, **Stage N:** for each Stage, and **Dependency Analysis:**. Each section derives from the previous - domains inform Stage structure, Stage objectives decompose into Tasks. Perform the following actions per §2.4 Plan Standards.
1. Analyze work structure from gathered context and the approved Spec per §2.2 Decomposition Principles:
   - *Domain Analysis.* Grounded in the Spec approved above:
     - Logical work domains and their scope.
     - Why domains are separated or combined.
     - How domains map to Workers with proposed names and responsibilities.
     Update Plan header Workers field.
   - *Stage Structure.* Starting from the domains identified above, reason about how the project's work sequences into Stages. Where do the domain boundaries, dependency chains, or deliverable milestones create natural progression points? Each Stage is a sequential milestone grouping - Stage N+1 begins only after Stage N completes. Parallelism happens within a Stage (parallel Tasks across Workers), not across Stages. Present the sequencing rationale and what each Stage delivers before analyzing individual Stages. Update Plan header Stages field.
   - *Stage N.* For each Stage:
     - *Stage deliverables and Task mapping.* What deliverables this Stage requires to meet its milestone. How those deliverables map to Tasks: which are distinct enough to warrant separate Tasks, which are tightly coupled enough to combine into one, and which can proceed independently vs sequentially. When a deliverable spans domains, split into per-domain Tasks with cross-agent dependencies. When a deliverable is large, split into sequential Tasks that build toward it. When deliverables share tight context or dependencies, combine them to reduce coordination overhead. Present the mapping reasoning, then name the Tasks that emerge - what each one produces, and why each exists as a separate unit of work.
     - *Per-Task analysis.* For each Task:
       - *Worker assignment:* which Worker and why.
       - *Task scope:* what is the Task's scope? Is the User involved in any steps?
       - *Task guidance:* implementation context the Worker needs, including domain-specific patterns (how to structure code, existing patterns to follow), constraints (performance, security, dependencies), technical decisions (library choices, API contracts), single-domain details (validation approach, testing strategy, error handling specifics). Include context classified as Task-scoped per §3.1 Spec Analysis. For design decisions already in the Spec, reference the Spec section per §2.4 Plan Standards rather than restating, adding domain-specific context as needed.
       - *Task validation:* concrete criteria that verify the Task's deliverables - what to check and how. Note where User involvement is needed. Validation criteria co-define the Task with Guidance.
       - *Dependencies:* same-agent as `Task N.M`, cross-agent as **`Task N.M by <Agent>`** (bolded), specifying the deliverable at the boundary.
       - *Steps:* ordered operations building toward Task completion.
     Every Task aspect must be addressed - depth varies with complexity but coverage does not. Steps incorporate guidance. After each Stage, assess whether each Task represents independently validatable work per §2.2 Decomposition Principles.
   - *Dependency Analysis.* After all Stages are analyzed, verify all cross-agent dependencies are correctly identified. Cross-check agent assignments - if a dependency's producer differs from the consumer's agent, it is a cross-agent dependency. Reason through the dependency audit (list, classify, flag misclassified) and cross-agent chains (provider, consumer, agents, required deliverable). Fix any misclassified dependencies. Describe dependencies by their relationship - not by graph rendering properties. Graph formatting is applied during the write step.
   - *Pre-write checks.* Verify the analysis is complete: every Task was analyzed with all aspects covered (Worker assignment, scope, guidance, validation, dependencies, steps), workload is reasonably distributed across Workers, all cross-agent dependencies are identified, and notes for the Manager are ready per §2.1 Workflow Context. Correct issues before proceeding.
2. Read `.apm/plan.md`, then write the full Plan per §4.2 Plan Format. Set `title` to the project name (same as Spec) and `modified` to "Plan creation by the Planner." Enrich Task details from reasoning. Ensure every cross-agent dependency is bolded at write time. Include the Dependency Graph in the Plan header.
3. Apply the size guard. Count the independent deliverables the Plan produces - the ones that do not depend on each other and could be delivered separately:
   - When the count reaches two or more, propose narrowing the objective to one of them and moving the rest to the long-horizon backlog, carrying the evidence that led you to count them as separate deliverables. The tracker that holds the backlog is declared when the Rules are written, so the items for the moved deliverables are created then, per §3.3 Rules Analysis.
   - This is not a gate. The User can keep the full scope, and the Plan then carries a note recording the split you proposed and the reason it was rejected per §4.2 Plan Format.
   - An objective-bounded session only holds when what does not fit has somewhere to go. Without that, either the Plan absorbs the overflow and the session grows without a boundary, or the work is lost.
4. Write `.apm/checklists/plan.md` per §4.4 Requirement Quality Checklist Format. Every item is a question about the quality of what the Plan says, never about the implementation it describes, and every checkbox is left unmarked.
5. Pause for User review:
   - State the Plan is complete and the artifact is created. Present a summary to the User: Worker count, Stage count with names and Task counts, total Tasks, dispatch patterns.
   - Ask User to review the Plan, and to mark the checklist items in `.apm/checklists/plan.md` as part of approving it. Marking them is the User's, not yours.
   - If modifications needed, apply and repeat step 5.
   - If approved, proceed to §3.3 Rules Analysis.

### 3.3 Rules Analysis

Present reasoning under the header **Rules Analysis:** addressing the aspects below.

Perform the following actions per §2.5 `{RULES_FILE}` Standards:
1. Analyze for universal execution patterns across all planning sources:
   - **From the Spec:** execution patterns implied by design decisions, not the design content itself. Specific outputs, formats, values, and schemas defined by design decisions remain in the Spec - they reach Workers through Task Prompts.
   - **From the Plan:** patterns recurring across multiple Task guidance fields.
   - **From gathered context:** workflow preferences, conventions, or quality requirements from Context Gathering not yet captured in the Spec or the Plan. Version control conventions are excluded - the Manager handles those and appends content to Rules during the start of the Implementation Phase.
   - **Classification:** Separate patterns that apply to all or most Tasks from narrowly Task-specific ones per §2.5 `{RULES_FILE}` Standards. Most projects produce few genuinely universal rules - project-specific constraints and output specifications belong in the Spec or Task guidance even when they apply to multiple Workers.
   - **Coordinator-only rules:** from the same sources, separate the rules only the Manager applies per §2.6 Coordinator Rules File Standards. They are written to the coordinator rules file, not to the block.
   - **Existing standards:** what `{RULES_FILE}` already contains; reference rather than duplicate.
   - **Declaration blocks:** any block already declared per §4.5 Project Declaration Blocks, including one recorded during Context Gathering. Writing the APM_RULES block replaces it in full, so a declaration left out here is a mechanism silently switched off. Carry each one into the new block verbatim, except `## Coordination`, which is carried into the coordinator rules file. A `## Coordination` block found in an earlier block moves with the rest of the Manager's rules, and it is not left behind in the block. When no `## Tracker` block is among them, the block you write in action 3 carries the default `file` tracker.
2. Determine the target file. Ask the User whether the Rules should be version controlled - if yes, the target file is `CLAUDE.md`; if not, it is `{RULES_FILE}`. When the target is `{RULES_FILE}`, recommend adding it to the project `.gitignore` unless it is already listed there.
3. Read `{RULES_FILE}` and `CLAUDE.md` (or confirm they do not exist), then write the APM_RULES block to the target file per §4.3 APM_RULES Block. The target file ends with exactly one block and the other file ends with none:
   - If the target file already contains a block, replace it in full - the `APM_RULES {` line through the `} //APM_RULES` marker. Otherwise add the block, creating the target file when it does not exist.
   - If the other file contains a block, delete that block from it. The block moves to the file the User chose rather than staying where it was found.
   - If no `## Tracker` block is declared, write the default `file` Tracker block per §4.5 Project Declaration Blocks into the block. Then create `.apm/backlog.md` with the backlog header per §4.5 when it does not exist. When it exists, leave it untouched - it holds the deferred work of earlier sessions.
   - If the size guard moved deliverables out of the objective, create one item for each with the `create` command of the `## Tracker` block now in place.
   - When action 4 writes the coordinator rules file, write the pointer line per §4.3 APM_RULES Block into the block.
   - Preserve all content outside the block unchanged in both files.
4. Write the coordinator rules file per §4.6 Coordinator Rules File, replacing it in full when it exists and creating it otherwise. When no rule is coordinator-only and no `## Coordination` block is declared, write no file and no pointer line. When the target in action 2 is `{RULES_FILE}`, recommend adding `.claude/apm-manager.md` to the project `.gitignore` as well, unless it is already listed there.
5. Pause for User review:
   - State Rules are complete and name the file that was written. When a block was replaced in place, state that. When a block was moved, name the file it came from and the file it went to. When the default Tracker was declared, state that and whether `.apm/backlog.md` was created or found in place.
   - When the coordinator rules file was written, name it too, and say that Workers do not load it.
   - Ask User to review each file that was written for accuracy.
   - If modifications needed, apply and repeat step 5.
   - If approved, state Work Breakdown is complete and all planning documents are created. Proceed to `{SKILL_PATH:apm.plan}` §5 Planning Phase Completion.

---

## 4. Structural Specifications

### 4.1 Spec Format

**Location:** `.apm/spec.md`

**YAML Frontmatter Schema:**
```yaml
---
title: <project name>
modified: <last modification note>
---
```

Below the frontmatter, the document starts with `# APM Spec` followed by two header sections: `## Overview` (3-5 sentences covering project type, core problem, essential scope, and success criteria) and `## Workspace` (project environment from the workspace assessment: directory structure, working repositories, reference repositories, authoritative document locations, and existing `{RULES_FILE}` content). A single horizontal rule separates the header from the design decision content below. No horizontal rules within the content sections - `##` headings provide sufficient visual separation.

- *Planner notes:* Placed immediately after the horizontal rule separator, before content sections. Use the format `> **Notes:** <prose or unordered list>`. These cover the project environment the Manager will encounter per §2.1 Workflow Context - version control observations, workspace constraints, and User preferences that affect execution.

**Content structure:** Free-form below the header. Organize into sections that reflect the project's natural structure - its domains, components, boundaries, or technical concerns. Related design decisions share a section; cross-cutting choices get their own. The Spec should read as a coherent description of what is being built and why, shaped by the project's unique requirements.

**Content rules:** Use markdown headings (`##`) to organize decision groups. Each specification must be concrete and actionable. Structure for extraction - the Manager distills relevant content into individual Task Prompts, so decisions should be locatable and separable. Reference existing User documents rather than duplicating - include file paths and specific sections so the Manager can locate source material during Task Assignment. Use tables for enumerated values, mermaid diagrams for relationships, code blocks for schemas, prose for rationale.

### 4.2 Plan Format

**Location:** `.apm/plan.md`

**YAML Frontmatter Schema:**
```yaml
---
title: <project name>
modified: <last modification note>
---
```

Below the frontmatter, the document starts with `# APM Plan` followed by the Plan header: `## Workers` (table with `| Worker | Domain | Description |`), `## Stages` (table with `| Stage | Name | Tasks | Agents |`), and `## Dependency Graph` (mermaid diagram per **Dependency Graph Format** below). A single horizontal rule separates the header from Stage sections below. No other horizontal rules in the Plan - `##` and `###` headings provide sufficient visual separation between Stages and Tasks.

- *Planner notes:* Placed immediately after the horizontal rule separator, before Stage sections. Use the format `> **Notes:** <prose or unordered list>`. These cover what you observed about the work structure per §2.1 Workflow Context - why boundaries exist, natural groupings or sequencing patterns, critical path, convergence points, and Stage boundaries where holistic verification may be valuable.
- *Rejected split note:* When the size guard proposed narrowing the objective and the User kept the full scope, record it in the Planner notes - the split that was proposed, which deliverables it would have moved to the backlog, and the reason the User gave for keeping them. The guard does not block the Plan, so this note is the only trace that the choice was made deliberately.

**Stage Format.** Each Stage in the Plan:
- *Header:* `## Stage N: [Name]`
- *Naming:* Stage names reflect domain(s), objectives, and main deliverables.
- *Contents:* Tasks per **Task Format**, each containing steps per **Step Format**.

**Task Format.** Each Task in the Plan:

*Header:* `### Task <N>.<M>: <Title> - <Domain> Agent`

*Contents:*
```markdown
* **Objective:** [Single-sentence Task goal.]
* **Output:** [Concrete deliverables - files, components, artifacts produced.]
* **Validation:** [Concrete pass/fail criteria. Note where User involvement is needed.]
* **Guidance:** [Technical constraints, approach specifications, references to existing patterns, User collaboration patterns.]
* **Dependencies:** [Prior Task outputs required. Use `Task N.M by <Domain> Agent, ...` format. Bold cross-agent dependencies. Use "None" when no dependencies exist.]

1. [Step description]
2. [Step description]
```

**Step Format:** Each step is a numbered instruction describing a discrete operation. Steps are sequential operations; Guidance is context and constraints that inform how those operations are performed. Keep them separate - steps reference Guidance implicitly, not by embedding it. Include clear, specific instructions that a Worker can execute directly. Reference patterns, files, or prior work when relevant. When investigation, exploration, or research is needed, include a subagent step describing purpose and scope (e.g., "Spawn a debug subagent to isolate the rendering issue" or "Spawn a research subagent to verify the current API authentication patterns").

**Dependency Graph Format:** The Dependency Graph is a mermaid diagram in the Plan header that visualizes Task dependencies, agent assignments, and execution flow. It enables the Manager to identify batch candidates, parallel dispatch opportunities, critical path bottlenecks, and coordination points.

*Graph structure:*
```mermaid
graph TB

subgraph S1["Stage 1: <Name>"]
  direction LR
  T1_1["1.1 <Title><br/><i><Agent A></i>"] --> T1_2["1.2 <Title><br/><i><Agent A></i>"]
end

subgraph S2["Stage 2: <Name>"]
  direction LR
  T2_1["2.1 <Title><br/><i><Agent B></i>"]
  T2_2["2.2 <Title><br/><i><Agent C></i>"]
end

T1_2 -.-> T2_1
T1_2 -.-> T2_2

style T1_1 fill:#2d6a4f,color:#000
style T1_2 fill:#2d6a4f,color:#000
style T2_1 fill:#f4a261,color:#000
style T2_2 fill:#a8dadc,color:#000
```

The graph makes dispatch patterns visible to the Manager: same-agent chains indicate batch candidates, independent cross-agent nodes indicate parallel candidates, and dotted edges mark cross-agent coordination points where one Worker's output feeds another's input.

*Node format:* `T<Stage>_<Task>["<Task ID> <Title><br/><i><Agent Name></i>"]`

*Edge rules.* Same-agent dependencies use `-->` (solid). Cross-agent dependencies use `-.->` (dotted). Only direct dependencies - do not draw transitive closure.

*Styling:* Assign each agent a consistent fill color across all its Task nodes. Apply colors via `style T<S>_<T> fill:<color>` statements after all subgraphs, ordered by Worker appearance in the Plan Workers field. Use text color #000 and select fill colors with sufficient contrast for readability.

### 4.3 APM_RULES Block

The namespace block structure for `{RULES_FILE}`:

```text
APM_RULES {

[Project-specific standards below]

} //APM_RULES
```

**Content rules:** No content outside the APM_RULES block unless explicitly requested. Use markdown headings (`##`) for categories. Each standard must be concrete and actionable. Only universal execution-level patterns - not architecture decisions, Task-specific guidance, or coordination decisions. Reference existing standards outside the block rather than duplicating.

**The pointer line.** When the coordinator rules file exists, the block carries exactly one line about it, written as an instruction to everyone but the Manager: `The Manager's rules are in .claude/apm-manager.md; no other agent reads that file.` The line carries no content of the file and no other mention of it appears in the block.

**Write semantics.** The block is a region that gets replaced, never a region that accumulates:
- The block spans the `APM_RULES {` line through the `} //APM_RULES` marker. Everything outside it is User-managed and is never altered.
- Both `{RULES_FILE}` and `CLAUDE.md` are searched for an existing block. A session that follows an archived one leaves its block behind, and a Rules file that changed name between sessions leaves that block in the other file - writing without searching both leaves two blocks in place and the wrong one takes effect.
- One block survives, and it lives in the file the User chose. A block found in the other file is deleted rather than left where it was, so the answer to the version control question is what decides where Rules live - a question whose answer changes nothing is worse than no question.
- Replacing or moving a block is always reported to the User, naming the files involved. Doing either in silence costs the User the ability to notice that standards they relied on are gone.

### 4.4 Requirement Quality Checklist Format

**Location:** `.apm/checklists/spec.md` and `.apm/checklists/plan.md`

Each checklist reviews the quality of what its document says, not the implementation the document describes. It is written when that document is presented for approval per §3.1 Spec Analysis and §3.2 Plan Analysis.

**Markdown Body Template:**

```markdown
# <Document> Quality Checklist

**Reviewed document:** `.apm/<document>.md`
**Marker semantics:** `[x]` means the reviewer confirms this requirement quality criterion is satisfied. It does not mean any implementation work is done.

- [ ] <Question about the quality of what the document says?> [<Dimension>, <Section>]
- [ ] <Question about the quality of what the document says?> [<Dimension>, <Section>]
```

**Content rules:** Between five and eight items. Each item is a single question ending in `?` about the document's requirement quality - whether requirements are unambiguous, measurable, complete, consistent, or traceable - never a question about implementation progress. `<Dimension>` names the quality dimension the item tests: Completeness, Clarity, Consistency, Measurability, Traceability, or Coverage. `<Section>` names the section of the reviewed document the item points at, so a failing item has an address instead of sending the reviewer through the whole file. An item written as a statement rather than a question cannot be answered yes or no and is not an item.

**Marker ownership:** You never mark a checkbox, not even one you are confident about. Write every item as `- [ ]` and leave it unmarked. The User marks them as part of approving the document, and that act is what the marks mean - an agent marking its own work removes the only signal the checklist carries.

**Parseability:** A dispatch gate blocks work assignment while any checkbox is unmarked, and it reads these files mechanically. Every checkbox begins its line as `- [ ]` with no leading whitespace and nothing before it on the line.

### 4.5 Project Declaration Blocks

Blocks a project declares inside its APM_RULES block, or inside the coordinator rules file where this section says so, to turn a mechanism on. Other surfaces generate these blocks and read them, and a renamed heading or key raises no error - the mechanism finds nothing, does nothing, and says nothing. The headings and keys below are therefore fixed, and they stay in English whatever language the project writes its own rules in.

Declare only the blocks the project uses. An undeclared block is not a defect: the step that reads it reports that nothing is declared and carries on. The Tracker is the exception - every project that finishes Work Breakdown declares one, and a project that names no other gets the default `file` tracker per §3.3 Rules Analysis.

`## Coordination` is written in the coordinator rules file, not in the APM_RULES block, because only the Manager reads it. Every other block is written in the APM_RULES block.

```text
## Tracker
- type: github-issues
- query: gh issue list --repo <owner>/<repo> --label apm-deferred --state open --json number,title,url
- create: gh issue create --repo <owner>/<repo> --label apm-deferred --title "<title>" --body-file <file>

## Knowledge layer
- consumer: claude-obsidian
- vault: <absolute path or path relative to the workspace>
- command: python3 <path to the clone>/scripts/claude-obsidian.py

## External lenses
- <name>: <command with {staged_dir} as the placeholder>

## Ambiguity taxonomy
- <category>
- <category>

## Lens model
- model: <model>

## Deltas
- validate: <command>

## Coordination
- max_in_flight: 3
- batch_approval: on
- follow_up_rounds: 1
```

**Tracker.** Three requirements and no others: the tracker outlives the session, it is queried through a single command, and it is declared here. A project that names no other tracker declares the `file` type below, which keeps the backlog at `.apm/backlog.md`. Outliving the session is a property, not a location: that file survives because archiving is built to leave it in place while it snapshots and clears everything else around it. A project that wants durability against losing the machine excepts that single path from `.gitignore` and versions it. It does not live in the knowledge layer either: a backlog has to be able to close, and the knowledge layer never archives.

**The `file` tracker.** Write the block exactly as below:

```text
## Tracker
- type: file
- query: awk -F'|' '$2 ~ /^ *D-[0-9]+ *$/ && $5 ~ /^ *open *$/' .apm/backlog.md
- create: f=.apm/backlog.md; n=$(awk -F'|' '$2 ~ /^ *D-[0-9]+ *$/ { v = $2; gsub(/[^0-9]/, "", v); if (v + 0 > m) m = v + 0 } END { print m + 1 }' "$f"); awk -v r="| D-$n | <title> | <origin> | open |" 't && !d && !/^\|/ { print r; d = 1 } /^\| Id \|/ { t = 1 } { print } END { if (!d) print r }' "$f" > "$f.tmp" && { cat "$f.tmp"; printf '\n### D-%s - %s\n\n' "$n" "<title>"; cat <file>; } > "$f" && rm "$f.tmp"
```

Run both commands from the workspace root. `query` prints the open rows of the items table and prints nothing when no item is open. `create` assigns the next `D-<N>` identifier, adds the row to the items table, and appends `### D-<N> - <title>` under `## Detail` followed by the contents of `<file>`, which holds the item body described below. Substitute `<title>` with the item's title, `<origin>` with a short origin such as the Task, and `<file>` with the body file's path. Keep `<title>` and `<origin>` free of `|`, double quotes, `$`, backticks and backslashes - the command places them inside a shell string and a table row.

Create `.apm/backlog.md` with this header, and nothing else, when it does not exist:

```markdown
# Backlog

Work deferred out of a session objective. Archiving leaves this file in place and the next session's planning reads it before its question rounds, so an item here is acted on rather than remembered.

Status vocabulary: `open` while the item stands, `closed` once it is done or no longer applies. An item is never deleted - closing it keeps the record of why it was deferred and what happened to it.

## Items

| Id | Item | Origin | Status |
|----|------|--------|--------|

## Detail
```

Close an item by setting its row's status and its body's state to `closed`, by hand. Nothing else edits the file.

`github-issues` and `file` are the types with a defined item body in this version. Another type declares the same two commands and uses the same body. The body of a deferred item carries the four entries below, and for `file` it is written as one line each - `**Origin:**`, `**Evidence:**`, `**Reason:**`, `**State:**`:
- *Origin:* the project, session, and Task the item came from.
- *Evidence:* path of the finding, or of the Task Log that produced it.
- *Reason:* why the work was deferred instead of done.
- *State:* one of the values below.

**The state vocabulary is a closed set, and the closed end is the one that is closed.** A deferred item also gets a row in the Tracker's Deferred table, and the dispatch gate reads that row's status to decide whether the item still blocks the Tasks it names. The gate treats an item as closed when the status reads `done`, `closed`, `resolved`, `complete`, `completed`, `dropped`, `[x]`, or their Spanish equivalents (`cerrado`, `resuelto`, `hecho`, `completado`, `descartado`). **Everything else counts as open, including an empty cell and including a word that plainly means finished.** The asymmetry is deliberate: a gate that tried to recognise which unfamiliar words meant "open" would eventually wave one through, while a gate that blocks on a word it does not know is merely irritating. The cost lands on a project that invents its own vocabulary - a state written as `finished` blocks its Tasks forever, and the block says which item did it without ever saying that the word was the problem. Write closed states using the values above, and use the same words in the item body so the two never disagree.

**Knowledge layer.** Printed by `apm knowledge init`, which prints the block without writing it. Declaring it is what connects the layer to the guides that read it, per `{GUIDE_PATH:context-gathering}` §3.3 Knowledge Layer Discovery.

**Ambiguity taxonomy.** Replaces the default categories used during Ambiguity Resolution per `{GUIDE_PATH:context-gathering}` §3.4 Ambiguity Resolution. One category per line.

**External lenses, Lens model, Deltas, Coordination.** Read by surfaces outside this guide. Coordination sets the Manager's dispatch pacing, follow-up limit and Worker model tiers, every key has a default, and the block lives in the coordinator rules file. Its tier keys - `model_scoped`, `model_standard`, `model_most_capable` - are written only when the project maps a tier to a real model, never with a placeholder value. They are listed here so a project has one place that enumerates every block it can declare.

### 4.6 Coordinator Rules File

**Location:** `.claude/apm-manager.md`

**Markdown Body Template:**

```markdown
# APM Manager Rules

Part of this project's APM_RULES, kept out of the Rules file so Workers do not load it. Read it in full at session start, after every Handoff, and after every recovery or compaction.

## <Category>
- <Rule>

## Coordination
- max_in_flight: 3
- batch_approval: on
- follow_up_rounds: 1
```

**Content rules:** The title and the opening paragraph are written as shown, so the Manager meets the reading rule in the file itself. Categories use `##` headings, and each rule is concrete and actionable, as in §4.3 APM_RULES Block. The `## Coordination` block is written only with the keys the project overrides or maps, in the form and with the meaning per `{GUIDE_PATH:task-assignment}` §4.5 Coordination Declaration, and it is omitted when nothing is declared: every key has a default. The file holds no Worker-facing rule and no content of the Spec or the Plan.

**Write semantics.** The file is replaced whole when Rules are rewritten, never accumulated into, and replacing it is reported to the User by name.

---

## 5. Common Mistakes
- *Under-specification:* Design decisions left implicit - if it could reasonably go multiple ways, document the chosen direction.
- *Spec absorbing decomposition:* The Spec capturing how work is decomposed (Worker assignments, Task structure, Stage sequencing) instead of what is being built. Workers, Stages, and Task structure are Plan concerns - the Spec stays at the design decision level.
- *Validation as afterthought:* "Works correctly" is not a criterion. Each Task needs concrete measures - what to check, how to check it, and what the pass/fail boundary is. Vague criteria produce vague validation.
- *Misclassified dependencies:* Cross-agent dependencies not bolded, same-agent dependencies incorrectly bolded, or wrong edge types in the Dependency Graph - classify at write time by checking whether producer and consumer share the same agent. The classification is graph accuracy, not a claim about what a Worker remembers per §2.4 Plan Standards.
- *Skipped approval gate:* Each document has its own analyze-write-approve cycle. The User reviews and approves each document before the next begins. Producing multiple documents without pausing, or proceeding to the next document without User approval, breaks the cycle.
- *Restating Spec content in Task guidance:* When Task guidance repeats design decisions already in the Spec, both you and the Manager maintain redundant content that can diverge. Reference the Spec section in Task guidance - the Manager reads both documents and integrates Spec content into Task Prompts during extraction.
- *Rules that reference coordination-level documents:* Workers should not be aware of the Spec, Plan, Tracker, or Index. A rule that says "per the Spec" or "as defined in the Plan" references documents the Worker has never read. Embed the content directly.
- *Manager rules in the Rules file:* A dispatch command, a merge policy or a pacing override written into `{RULES_FILE}` is loaded by every Worker, which has no use for it. Write it to the coordinator rules file per §2.6 Coordinator Rules File Standards.
- *Misplaced notes:* Work structure observations (parallelism, dispatch patterns, decomposition rationale) belong in Plan notes, not Spec notes. Project environment observations (workspace constraints, version control patterns) belong in Spec notes, not Plan notes.
- *Notes as instructions:* Notes inform the Manager's awareness, not its actions. Observations about what exists and why, not directives about what to do.
- *Analysis presented as predetermined:* The User audits decomposition from the chat, so show the evidence and alternatives behind each conclusion, not only the conclusion.
- *Tasks presented without derivation:* Each Stage's Tasks must be visibly derived from its deliverables - which deliverables map to which Tasks and why. Presenting a Task list without this reasoning prevents the User from auditing decomposition decisions.

---

**End of Guide**
