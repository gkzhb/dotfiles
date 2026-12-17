#!/usr/bin/env python3
"""Reuse or create a local tuios session for an existing Git worktree (worktree-session / prefix+t)."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

TV_ROOT = Path(__file__).resolve().parent.parent / 'television'


class Error(Exception):
    pass


def clean_git_env():
    # Caller Git overrides must not bind a different repository to this session.
    return {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}


def run(*args, env=None, ok=(0,)):
    try:
        result = subprocess.run(args, capture_output=True, env=env, timeout=15)
    except subprocess.TimeoutExpired as exc:
        raise Error('Command timed out; inspect session state before retrying.') from exc
    if result.returncode not in ok:
        raise Error(os.fsdecode(result.stderr or result.stdout).strip() or
                    f'{args[0]} exited {result.returncode}')
    return result


def data(result):
    try:
        return json.loads(result.stdout)
    except (ValueError, UnicodeError) as exc:
        raise Error('Invalid JSON from tuios; no session created.') from exc


def canonical(value):
    if not isinstance(value, str) or not os.path.isabs(value) or '\0' in value:
        return None
    return os.path.realpath(value)


def git_root(path):
    if not canonical(path) or not os.path.isdir(path):
        return None
    result = run('git', '-C', path, 'rev-parse', '--show-toplevel', env=clean_git_env(), ok=(0, 128))
    if result.returncode:
        return None
    return canonical(os.fsdecode(result.stdout.removesuffix(b'\n')))


def validate_worktree(path):
    target = canonical(path)
    if not target or not os.path.isdir(target) or git_root(target) != target:
        raise Error('Selection is not an existing Git worktree root.')
    # Do not accept an arbitrary directory or create a Git worktree.
    listing = run('git', '-C', target, 'worktree', 'list', '--porcelain', '-z', env=clean_git_env()).stdout
    paths = [canonical(os.fsdecode(field[9:])) for field in listing.split(b'\0')
             if field.startswith(b'worktree ')]
    if target not in paths:
        raise Error('Selection is not a registered Git worktree.')
    return target


def list_sessions():
    result = run('tuios', 'ls', '--json', ok=(0, 3))
    sessions = data(result)
    if not isinstance(sessions, list) or any(
            not isinstance(row, dict) or not isinstance(row.get('name'), str)
            or not row['name'] or '\0' in row['name'] for row in sessions):
        raise Error('Invalid session listing; no session created.')
    # Stopped-daemon listings omit all directory/worktree facts. Refuse to
    # duplicate renamed saved sessions rather than guessing from their names.
    if sessions and (result.returncode == 3 or any(row.get('saved') for row in sessions)):
        raise Error('Daemon is stopped: use ta / tuios attach to restore saved sessions, then retry worktree-session.')
    return sessions


def list_panes():
    listing = data(run('tuios', 'list-windows', '--all', '--json'))
    if not isinstance(listing, dict) or not isinstance(listing.get('panes'), list):
        raise Error('Invalid pane listing; no session created.')
    if listing.get('errors'):
        raise Error('Incomplete pane listing; resolve tuios read errors before retrying.')
    panes = listing['panes']
    if any(not isinstance(pane, dict) for pane in panes):
        raise Error('Invalid pane listing; no session created.')
    return panes


def session_repo_root(session):
    if not session:
        raise Error('Run inside tuios, or pass --session NAME.')
    sessions = list_sessions()
    matches = [row for row in sessions if row.get('name') == session]
    if len(matches) != 1 or matches[0].get('saved'):
        raise Error('Current session is unavailable; not guessing another project.')
    source = matches[0]
    worktree = source.get('worktree')
    if worktree is not None:
        if not isinstance(worktree, dict):
            raise Error('Session worktree is unavailable.')
        for key in ('path', 'repo_root'):
            if key == 'path' and worktree.get('gone'):
                continue
            path = canonical(worktree.get(key))
            if path and os.path.isdir(path):
                root = git_root(path)
                if root:
                    return root
        raise Error('Session worktree is unavailable.')

    windows = source.get('windows')
    if not isinstance(windows, list) or not windows or not isinstance(windows[0], dict):
        raise Error('Session has no project window.')
    first = windows[0].get('id')
    panes = list_panes()
    pane_matches = [pane for pane in panes if first and pane.get('window_id') == first
                    and pane.get('session') == session]
    if len(pane_matches) != 1:
        raise Error('Session project window is unavailable.')
    pane = pane_matches[0]
    if pane.get('popup') or pane.get('untrusted') or pane.get('host') not in (None, '', 'local'):
        raise Error('Project window is not a trusted local pane.')
    cwd = canonical(pane.get('cwd'))
    if not cwd or not os.path.isdir(cwd):
        raise Error('Project directory is missing or invalid.')
    root = git_root(cwd)
    if not root:
        raise Error('Current session project is not a Git repository.')
    return root


def matching_sessions(sessions, target):
    matches = []
    fallback = []
    for row in sessions:
        worktree = row.get('worktree')
        if worktree:
            if not isinstance(worktree, dict):
                raise Error('Invalid worktree metadata; no session created.')
            if canonical(worktree.get('path')) == target:
                matches.append(row)
        else:
            fallback.append(row)
    if fallback:
        panes = list_panes()
        roots = {}
        for row in fallback:
            windows = row.get('windows') or []
            if not windows:
                continue
            if not isinstance(windows, list) or not isinstance(windows[0], dict):
                raise Error('Invalid window metadata; no session created.')
            first = windows[0].get('id')
            for pane in panes:
                # The first window is the session's project, as in tuios's
                # own grouping. A later/popup/remote pane must not bind it.
                if (pane.get('session') != row['name'] or not first
                        or pane.get('window_id') != first or pane.get('popup')
                        or pane.get('untrusted') or pane.get('host') not in (None, '', 'local')):
                    continue
                cwd = pane.get('cwd')
                if canonical(cwd):
                    if cwd not in roots:
                        roots[cwd] = git_root(cwd)
                    if roots[cwd] == target:
                        matches.append(row)
                break
    return matches


def switch_client(source=None):
    clients = data(run('tuios', 'list-clients', '--json'))
    if not isinstance(clients, list) or any(not isinstance(client, dict) for client in clients):
        raise Error('Invalid client listing; no session created.')
    source = os.environ.get('TUIOS_SESSION') if source is None else source
    candidates = [client for client in clients if not source or client.get('session') == source]
    if len(candidates) != 1 or not isinstance(candidates[0].get('client_id'), str):
        raise Error('Expected one attached source client; no session created.')
    return candidates[0]['client_id']


def enter_popup_terminal_mode(source):
    if not source:
        raise Error('Popup terminal mode requires --session NAME.')
    # run-command selects an attached client, not a client UUID. With several
    # viewers skip only this convenience: the current UI can enter mode with i.
    clients = data(run('tuios', 'list-clients', '--json'))
    if not isinstance(clients, list) or any(not isinstance(c, dict) for c in clients):
        raise Error('Invalid client listing.')
    viewers = [c for c in clients if c.get('session') == source]
    if not viewers:
        raise Error('No client is showing the source session.')
    if len(viewers) > 1:
        return False
    reply = data(run('tuios', 'call', 'run-command',
                     json.dumps({'session': source, 'command': 'TerminalMode'})))
    if isinstance(reply, dict) and reply.get('success') is False:
        raise Error(str(reply.get('error') or reply.get('message') or 'Failed to enter terminal mode.'))
    return True


def create_session(target):
    # Let tuios choose its ordinary session-N identity, including on a cold
    # daemon. new --detach has no JSON flag; accept only its automatic-name
    # acknowledgement, never infer a target from an unrelated session listing.
    result = run('tuios', 'new', '--detach', '--cwd', target)
    created = re.search(r"^Created detached session '(session-[0-9]+)'\.",
                        os.fsdecode(result.stdout), re.MULTILINE)
    if not created:
        raise Error('Cannot read the newly created session identity; inspect tuios ls before retrying.')
    return created[1]


def open_worktree(path, switch, source=None):
    target = validate_worktree(path)
    sessions = list_sessions()
    matches = matching_sessions(sessions, target)
    current = os.environ.get('TUIOS_SESSION') if source is None else source
    # Prefer our own matching session, then the most recently used one.
    matches.sort(key=lambda row: (row['name'] == current,
                                 row.get('last_active') or 0, row['name']), reverse=True)
    client = switch_client(current) if switch and not matches else None
    name = matches[0]['name'] if matches else create_session(target)
    if switch:
        params = {'name': name}
        if client:
            params['client'] = client
        elif source is not None and source:
            params['session'] = source
        # JSON name bypasses host/option parsing, including colons and quotes.
        run('tuios', 'call', 'switch-session', json.dumps(params))
    else:
        # local: keeps a custom name such as build:api on this machine.
        # Attach is interactive and intentionally has no subprocess timeout.
        return subprocess.call(['tuios', 'attach', '--', 'local:' + name])
    return 0


def decode_worktree_token(selection):
    helper = TV_ROOT / 'tv-helper.py'
    result = run(sys.executable, str(helper), 'worktree-path', selection)
    parts = [part for part in result.stdout.split(b'\0') if part]
    if len(parts) != 1:
        raise Error('Invalid worktree selection.')
    return os.fsdecode(parts[0])


def pick_worktree(source, terminal_mode=False):
    for dependency in ('git', 'tv', 'tuios'):
        if not shutil.which(dependency):
            raise Error(f'Missing executable: {dependency}')
    repo = session_repo_root(source)
    manual_input = False
    if terminal_mode:
        manual_input = not enter_popup_terminal_mode(source)
    argv = ['tv', 'git-worktrees', repo,
            '--config-file', str(TV_ROOT / 'tuios-session-switcher.toml'),
            '--cable-dir', str(TV_ROOT / 'cable'),
            '--no-remote',
            '--input-prompt', 'Worktree> ']
    header = ('Multiple clients: press i in this UI to type' if manual_input else
              'Enter: switch/create worktree session · Esc: cancel · Ctrl-/: preview')
    argv += ['--input-header', header]
    # tv renders its UI on stderr/tty; capture only the opaque selection token.
    result = subprocess.run(argv, stdout=subprocess.PIPE, env=clean_git_env())
    if result.returncode == 130:
        return 0
    if result.returncode:
        raise Error(f'Television exited {result.returncode}')
    lines = result.stdout.decode('utf-8', errors='strict').splitlines()
    if not lines or (len(lines) == 1 and not lines[0]):
        return 0
    if len(lines) != 1:
        raise Error('Unexpected Television selection.')
    destination = decode_worktree_token(lines[0])
    return open_worktree(destination, True, source=source)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--switch', action='store_true')
    mode.add_argument('--attach', action='store_true')
    mode.add_argument('--pick', action='store_true',
                      help="Pick a Git worktree of the session's repository and switch to its session")
    parser.add_argument('--session', default=None,
                        help='Source tuios session (default: TUIOS_SESSION)')
    parser.add_argument('--terminal-mode', action='store_true',
                        help='Enter terminal mode for this popup (requires --pick)')
    parser.add_argument('path', nargs='?')
    args = parser.parse_args(argv)
    try:
        if args.terminal_mode and not args.pick:
            raise Error('--terminal-mode requires --pick.')
        if args.pick:
            if args.path is not None:
                raise Error('--pick does not accept a path argument.')
            source = os.environ.get('TUIOS_SESSION') if args.session is None else args.session
            return pick_worktree(source, terminal_mode=args.terminal_mode)
        if not args.path:
            raise Error('A worktree path is required.')
        return open_worktree(args.path, args.switch, source=args.session)
    except (Error, OSError, UnicodeError) as exc:
        message = ''.join(c if c.isprintable() else ' ' for c in str(exc))
        print('worktree-session: ' + message, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == '__main__':
    sys.exit(main())
