# agent-sandbox

Run agents like [Claude Code](https://docs.anthropic.com/en/docs/claude-code) in a disposable, hardened Docker container that can see only the repositories that I permit by arguments at call time.
Read-only by default.

> Unofficial personal project, not affiliated with Anthropic.

## Example

```bash
abox ~/code/my-project            # resume a session, repo mounted read-only
abox --new ~/code/my-project      # start a new session
abox --rw ~/code/my-project       # allow edits
```

## Why I built this

I didn't want to install and run an AI agent directly on my machine, for security and privacy reasons. Also, to understand existing codebases, trace problems and talk through ideas read access is
enough. A few other features I wanted:

- Changing write access or adding repos to the conversation should be simple and fast -> new container with different options.
- I wanted to save chat history even though the container is deleted after every use -> the claude config volume gets mounted in each session/container.

I tried devcontainers too, but since right now I am working alone, a context and agent artifacts that can be shared through the repo are not needed, especially if I make the project public. Also, if I
needed the agent to see multiple repos it was complicated to change that.

## How it works

- There is one image that is built once and contains everything needed. Creating a container from it takes no time.
- The `claude-config` volume is mounted in each container and holds the following: login, settings, conversations and memory.
- Each container mounts only the repos I pass, under `/workspaces/<folder name>` inside the container, with the **first repo** being the "main" repo aka the **working-directory**.
- Claude Code stores conversations and project memory per working-directory path. This means that as long as the "main" repo's name doesn't change, the chat can be easily resumed with `--resume` (
  which is the default, so it doesn't need to be passed to `abox`), and a new chat can be started anytime with `--new`. Also the container is named after the working-directory (multiple sessions to
  the same
  repo are not a problem:
  `abox-<repo>`, then `abox-<repo>-2`, …).
- The container is removed when I exit it.

## Security

Every container runs with these settings by default:

| Setting                            | Effect                                                                          |
|------------------------------------|---------------------------------------------------------------------------------|
| non-root user (`node`, uid 1000)   | no root inside the container                                                    |
| `--cap-drop=ALL`                   | the agent's processes get no Linux capabilities                                 |
| `--security-opt no-new-privileges` | no privilege gain through setuid binaries                                       |
| `--read-only` + `--tmpfs /tmp`     | the container's own filesystem can't be modified; scratch space lives in memory |
| `--pids-limit 256`                 | fixed number of max processes                                                   |
| `--memory 4g --memory-swap 4g`     | memory cap and no swap                                                          |
| `--init`                           | forward signals and reap processes                                              |
| `--mount …,readonly`               | mount repos readonly                                                            |

### What it doesn't protect against

- Network access remains unrestricted. Everything the agent can read could potentially leave the machine. For example the contents of a `.env`. The workaround could be to only run the agent container
  on
  a fresh clone that doesn't contain any secrets.
- Claude login can be read by anything running inside the container.
- The container still shares the host kernel, so this remains an attack surface.
- All sessions share one config volume, so an agent can read other projects' conversations and change settings that later sessions use. Setting a different `ABOX_VOLUME` would help with that but in
  this case a new login would always be needed.
- `--rw` includes `.git`. An agent with write access could add git hooks or config that later run on the host.

## Requirements

- Linux with Docker.
- Your host user should have **uid 1000**, which matches the `node` user in the image (check with `id -u`). With a different uid, read-only use mostly works, but `--rw` writes will fail or produce
  files owned by the wrong user.

## Setup

**1. Build the image.**

```bash
git clone https://github.com/nohabrafi/agent-sandbox.git
cd agent-sandbox
docker build -t abox:dev .
```

**2. Create the shared config volume.**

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
abox [--rw] [--new] [--no-git] <repo> [<repo>...]       # start the agent with these repos mounted
cd /project && abox .                                   # pick a previous chat in this folder 
abox ls                                                 # list running abox containers
abox sh <name>                                          # open a shell in a running container
ABOX_VOLUME=work-config abox ~/code/project             # use another volume to separate the chat history, for this run only. Requires login
ABOX_IMAGE=abox:dev2 abox ~/code/project                # use another image for this run only
```

| Option     | Meaning                                                    |
|------------|------------------------------------------------------------|
| `--rw`     | Mount the repos writable (default: read-only)              |
| `--new`    | Start a new session (default: pick one to resume)          |
| `--no-git` | Start a session in a directory that doesn't contain `.git` |

| Variable      | Default         | Purpose                |
|---------------|-----------------|------------------------|
| `ABOX_IMAGE`  | `abox:dev`      | Image to run           |
| `ABOX_VOLUME` | `claude-config` | Config volume to mount |

## Updating Claude Code

Auto-updates are disabled in the image with `DISABLE_AUTOUPDATER=1`, because updates inside a disposable container wouldn't make sense. To update Claude Code an image rebuild is needed:

```bash
docker build --no-cache -t abox:$(date +%F) -t abox:dev .
```

- The date tag keeps the previous version available. Another image version can thus be run with `ABOX_IMAGE=abox:<older date> abox …`
- The `--no-cache` makes sure that `docker build` does NOT use the build cache so every build step runs again

## Design notes

- `--mount` instead of `-v` because `-v` silently creates an empty directory when the source path doesn't exist but `--mount` prints an error message instead
- `GIT_OPTIONAL_LOCKS=0` stops `git status` from writing which wouldn't work in case the repo is mounted read-only

## Limitations

- `--rw` applies to all repos in one call. Mixing read-only and writable repos isn't supported yet
- Repo paths containing a comma break the `--mount` syntax
- `/tmp` is mounted `noexec` (Docker's default for tmpfs), so scripts in `/tmp` must be run through their interpreter (`bash /tmp/x.sh`)
- If a repo's name changes then for the same project a new chat is started. However, when claude code starts with the `--resume` flag then the resume list opens where pressing `Ctrl+A` shows all the
  other conversations (only if the same claude-config volume is used). Start abox once in the renamed repo first, then running this:

  ```bash 
  docker run --rm -v claude-config:/c abox:dev \
  mv /c/projects/-workspaces-<old-repo-name>/<file-name>.jsonl \
     /c/projects/-workspaces-<new-repo-name>/     
  ``` 

  on the host machine moves the chat from the old to the new location so it can be continued in the new repo. Copying/moving chats can work with
  unrelated
  repos too.

## Further ideas

- Network request visibility: route the container's traffic through a proxy sidecar on an internal Docker network, to see every request the agent makes.
- Egress allowlist: allow only the hosts the agent actually needs.
- Dashboard: a small web UI showing those requests live.
- Per-repo read-only and writable mounts in one call.
- Other agents: support command line agents besides Claude Code by adding a small command set per tool. On first launch, the script asks which agent you want to use.
- Contexts: start a session with a predefined brief, for example `abox --context=git-log-check ./repo`, which gives the agent a task-specific system prompt (for example with git-log-check the task
  could be preparing a repo for a public release).

## License

[MIT](LICENSE)