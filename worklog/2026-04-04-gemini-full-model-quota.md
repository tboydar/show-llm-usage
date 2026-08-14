# 2026-04-04 Gemini Full Model Quota + Reset Countdowns

## Problem

The Gemini quota fetch script (`fetch-gemini-usage.sh`) only returned **3 models** (2.5 series), missing the newer Gemini 3.x preview models that should appear in the floating window app.

| Before | After |
|--------|-------|
| gemini-2.5-flash | gemini-2.5-flash |
| gemini-2.5-flash-lite | gemini-2.5-flash-lite |
| gemini-2.5-pro | gemini-2.5-pro |
| | **gemini-3-flash-preview** |
| | **gemini-3-pro-preview** |
| | **gemini-3.1-pro-preview** |

## Root Cause

```mermaid
%%{init: {'theme': 'dark'}}%%
flowchart LR
    A["fetch script<br/>sends empty {}"] -->|POST| B["retrieveUserQuota"]
    B -->|returns| C["3 models only<br/>(2.5 series)"]

    style A fill:#8b0000,stroke:#ff6666,color:#fff
    style C fill:#8b0000,stroke:#ff6666,color:#fff
```

The script called `retrieveUserQuota` with an **empty body `{}`**, but Gemini CLI's source code shows it requires a `project` parameter obtained from a prior `loadCodeAssist` call.

## Fix: Two-Step Flow

```mermaid
%%{init: {'theme': 'dark'}}%%
sequenceDiagram
    participant S as fetch-gemini-usage.sh
    participant API as cloudcode-pa.googleapis.com

    S->>API: POST /v1internal:loadCodeAssist
    Note right of API: metadata: ideType, platform,<br/>pluginType: GEMINI,<br/>mode: HEALTH_CHECK
    API-->>S: { cloudaicompanionProject: "..." }

    S->>API: POST /v1internal:retrieveUserQuota
    Note right of API: { project: "<projectId>" }
    API-->>S: { buckets: [ 6 models ] }
```

## Investigation Path

```mermaid
%%{init: {'theme': 'dark'}}%%
flowchart TD
    A["Screenshot shows 5 models<br/>but JSON has only 3"] --> B["Web search:<br/>Gemini CLI quota API"]
    B --> C["Found gemini-cli-usage PyPI pkg<br/>uses same retrieveUserQuota"]
    C --> D["Read Gemini CLI source on GitHub<br/>packages/core/src/code_assist/"]
    D --> E["server.ts: loadCodeAssist + retrieveUserQuota"]
    D --> F["types.ts: RetrieveUserQuotaRequest<br/>needs project param"]
    D --> G["models.ts: 8 models defined<br/>including 3.x previews"]
    E --> H["Fix: add loadCodeAssist step<br/>pass project to quota call"]
    H --> I["6 models returned"]

    style A fill:#b8860b,stroke:#ffd700,color:#fff
    style I fill:#006400,stroke:#00ff00,color:#fff
```

## Changes

### `fetch-gemini-usage.sh`
- Added `loadCodeAssist` call to obtain `projectId`
- Pass `{ "project": "<projectId>" }` to `retrieveUserQuota`
- Result: **3 models -> 6 models**

### `Sources/main.swift`
- **Gemini section**: Parse ISO 8601 `reset_time` into countdown string
- **Z.ai section**: Parse `resets_at_epoch` (ms) into countdown
- **MiniMax section**: Changed `resetsInfo: String?` to `resetsSec: Int`, use `fmtCountdown()`

## Model Architecture (Gemini CLI)

```mermaid
%%{init: {'theme': 'dark'}}%%
graph TD
    subgraph "Gemini 3.x (Preview)"
        P1["gemini-3.1-pro-preview<br/>Pro tier"]
        P2["gemini-3-pro-preview<br/>Pro tier"]
        F1["gemini-3-flash-preview<br/>Flash tier"]
        FL["gemini-3.1-flash-lite-preview<br/>Flash-lite tier"]
    end

    subgraph "Gemini 2.5 (Stable)"
        S1["gemini-2.5-pro<br/>Pro tier"]
        S2["gemini-2.5-flash<br/>Flash tier"]
        S3["gemini-2.5-flash-lite<br/>Flash-lite tier"]
    end

    subgraph "Auto Routing"
        A1["auto-gemini-3"] -.-> P1
        A1 -.-> F1
        A2["auto-gemini-2.5"] -.-> S1
        A2 -.-> S2
    end

    style P1 fill:#4a0080,stroke:#9966ff,color:#fff
    style P2 fill:#4a0080,stroke:#9966ff,color:#fff
    style F1 fill:#005580,stroke:#66ccff,color:#fff
    style FL fill:#005555,stroke:#66ffcc,color:#fff
    style S1 fill:#4a0080,stroke:#9966ff,color:#fff
    style S2 fill:#005580,stroke:#66ccff,color:#fff
    style S3 fill:#005555,stroke:#66ffcc,color:#fff
    style A1 fill:#333,stroke:#999,color:#ccc
    style A2 fill:#333,stroke:#999,color:#ccc
```

## Commit

`a5f5847` — `feat: fetch all Gemini models via loadCodeAssist + add reset countdowns`
