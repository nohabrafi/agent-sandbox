# agent-sandbox

Run agents like [Claude Code](https://docs.anthropic.com/en/docs/claude-code) in a disposable, hardened Docker container that can see only the repositories you hand it, read-only by default.

```bash
abox ~/code/my-project            # resume a session, repo mounted read-only
abox --new ~/code/my-project      # start a new session
abox --rw ~/code/my-project       # allow edits
```

> Unofficial personal project, not affiliated with Anthropic.

## Why I built this

I didn't want to install and run an AI agent directly on my machine, for security and privacy reasons. Also, right now I mostly use Claude Code as a senior developer: to understand existing codebases by asking questions about them, trace problems and talk through ideas, not to generate whole features. For that I want:

- **Tight filesystem boundaries.** The agent should see only the repo (or repos) I'm asking about, nothing else on my machine.
- **Read-only by default.** If I only want answers, nothing should be able to change my code by accident.
- **Boundaries that are easy to change.** A different repo, an extra repo or write access should take seconds, not a config file in every project.
- **Persistent conversations.** Chat history and project memory must survive, even though the environment around them is thrown away.

My first attempt was a `.devcontainer` folder copied into each repo. It worked, but an extra folder had to live in the repository, and changing access was complicated. `abox` replaces it with one image, one volume and a simple command.

## How it works

```
 image  claude-box:dev        built once: Debian, git, ripgrep, Claude Code
   │
   ├── container abox-portfolio      ← disposable (--rm), one per session
   │      /workspaces/portfolio      ← your repo, bind-mounted read-only
   │      /home/node/.claude         ← volume "claude-config"
   │
   └── container abox-backend        ← several can run at the same time
          /workspaces/backend
          /home/node/.claude         ← same volume
```

- **The image** is built once and contains the tools. Creating a container from it takes a fraction of a second, so containers are treated as disposable.
- **The `claude-config` volume** holds everything worth keeping: login, settings, conversations and memory. It is the only persistent writable location.
- **Each container** mounts only the repos you pass, at `/workspaces/<folder name>`, and is removed when Claude exits.

### Sessions stay per project automatically

Claude Code stores conversations and project memory per working-directory path. Because a repo is always mounted at the same path (`/workspaces/<folder name>`) and the config volume is shared, every
project keeps its own history across containers. `abox` resumes the project's sessions, and `--new` starts a fresh one.

## Security model

Every container runs with:

| Setting                            | Effect                                                                          |
|------------------------------------|---------------------------------------------------------------------------------|
| non-root user (`node`, uid 1000)   | No root inside the container                                                    |
| `--cap-drop=ALL`                   | No Linux capabilities, even through an exploit                                  |
| `--security-opt no-new-privileges` | No privilege gain through setuid binaries                                       |
| `--read-only` + `--tmpfs /tmp`     | The container's own filesystem can't be modified; scratch space lives in memory |
| `--pids-limit 256`                 | A runaway process can't swamp the host                                          |
| `--memory 4g --memory-swap 4g`     | Hard memory cap, no swap                                                        |
| `--init`                           | Proper signal handling and cleanup of child processes                           |
| `--mount …,readonly`               | Repos are read-only unless you pass `--rw`                                      |

### What it does *not* protect against

Be clear about the limits:

- **Network access is unrestricted.** Anything the agent can read could be sent over the network. A read-only mount prevents changes, not leaks. Mount fresh clones rather than working copies that
  contain `.env` files or other secrets.
- **Your code goes to the model.** Claude Code sends the files it reads to Anthropic's API. That's how it works, not a leak, but it's worth being aware of.
- **The config volume contains your Claude login.** Anything running inside the container can read it.
- **A container is not a virtual machine.** It shares the host kernel. This setup guards well against accidents and sloppy tooling. It is not designed to contain a determined attacker.

## Requirements

- Linux with Docker
- Your host user should have **uid 1000**, which matches the `node` user in the image (check with `id -u`). With a different uid, read-only use mostly works, but `--rw` writes will fail or produce
  files owned by the wrong user.

## Setup

**1. Build the image.**

```bash
git clone https://github.com/<you>/claude-code-box.git
cd claude-code-box
docker build -t claude-box:dev .
```

**2. Create the config volume.**

```bash
docker volume create claude-config
```

**3. Put `abox` on your PATH.**

```bash
chmod +x abox.sh
ln -s "$PWD/abox.sh" ~/.local/bin/abox
```

Make sure `~/.local/bin` is on your `PATH`. The symlink means a `git pull` updates the command.

**4. Log in once.** Run `abox --new <some repo>` and log in to Claude Code. The login is stored in the volume.

## Usage

```
abox [--rw] [--new] <repo> [<repo>...]   start Claude with these repos mounted
abox ls                                  list running abox containers
abox sh <name>                           open a shell in a running container
```

| Option  | Meaning                                           |
|---------|---------------------------------------------------|
| `--rw`  | Mount the repos writable (default: read-only)     |
| `--new` | Start a new session (default: pick one to resume) |

- The **first repo** is the working directory. Its sessions and memory are used, and the container is named after it (`abox-<repo>`, then `abox-<repo>-2`, …).
- Further repos are mounted next to it for reference, for example a backend next to its frontend.

## Configuration

| Variable      | Default          | Purpose                |
|---------------|------------------|------------------------|
| `ABOX_IMAGE`  | `claude-box:dev` | Image to run           |
| `ABOX_VOLUME` | `claude-config`  | Config volume to mount |

## Updating Claude Code

Auto-updates are disabled in the image (`DISABLE_AUTOUPDATER=1`), because updates inside a disposable container would be lost. Rebuild instead:

```bash
docker build --no-cache -t claude-box:$(date +%F) -t claude-box:dev .
```

The dated tag keeps the previous version available. If an update misbehaves, run `ABOX_IMAGE=claude-box:<older date> abox …`.

## Design notes

- **`--mount` instead of `-v` for repos.** `-v` silently creates an empty root-owned directory when the source path doesn't exist. `--mount` fails loudly instead.
- **`CLAUDE_CONFIG_DIR` points into the volume,** so Claude Code's state file lives in the volume too, not next to it.
- **`GIT_OPTIONAL_LOCKS=0`** stops `git status` from trying to write to a read-only repo.
- **`exec docker run`** hands the terminal straight to Docker, so Ctrl+C and exit codes behave as expected.

## Limitations

- `--rw` applies to all repos in one call. Mixing read-only and writable repos isn't supported yet.
- Repo paths containing a comma break the `--mount` syntax.
- `/tmp` is mounted `noexec` (Docker's default for tmpfs), so scripts in `/tmp` must be run through their interpreter (`bash /tmp/x.sh`).

## Roadmap

- **Network visibility:** route the container's traffic through a proxy sidecar on an internal Docker network, to see every request the agent makes.
- **Egress allowlist:** allow only the hosts the agent actually needs.
- **Dashboard:** a small web UI showing those requests live.
- Per-repo read-only and writable mounts in one call.
- Other agents: support command line agents besides Claude Code by adding a small command set per tool. On first launch, the script asks which agent you want to use.
- Contexts: start a session with a predefined brief, for example agent-sandbox --context=git-log-check ./repo, which gives the agent a task-specific system prompt (such as preparing a repo for a
  public release) and mounts it read-only outside the repo.

## License

[MIT](LICENSE)