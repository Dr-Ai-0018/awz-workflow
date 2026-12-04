#!/usr/bin/env python3
"""Thin CLI entry point for the AWZ Reference Library.

The domain implementation is split under ``reference_library`` so the future
TUI can consume the same config, catalog, project and Git boundaries without
parsing this program's human-readable output.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, Iterable, List, NoReturn, Optional

from reference_library.catalog import (
    catalog_path,
    default_read_first,
    detect_license,
    detect_version,
    load_catalogs,
    repo_path_from_catalog,
    repository_state,
    sanitize_url,
    split_values,
    status_rows,
    validate_category,
    validate_license_url,
    validate_public_url,
    validate_reference_id,
)
from reference_library.config import SCHEMA_VERSION, default_config, ensure_library_layout, library_root, load_config
from reference_library.contracts import build_plan, operation_result, print_result, require_matching_plan, snapshot_paths
from reference_library.errors import ReferenceLibraryError
from reference_library.git_tools import require_git, run_git
from reference_library.paths import config_path, require_within, resolved_path
from reference_library.projects import (
    context_markdown,
    load_project_mapping,
    project_mapping_path,
    require_project,
    resolve_context_output,
)
from reference_library.storage import read_json, write_json_atomic, write_text_atomic
from reference_library.transactions import ReferenceTransaction


def write_stderr(message: str) -> None:
    print(f"Error: {message}", file=sys.stderr)


def emit_json_result(
    args: argparse.Namespace,
    operation: str,
    exit_code: int,
    *,
    dry_run: bool,
    plan: Optional[Dict[str, Any]] = None,
    data: Optional[Dict[str, Any]] = None,
    warnings: Optional[List[str]] = None,
    blocked_by: Optional[List[str]] = None,
    recovery: Optional[List[str]] = None,
) -> bool:
    if not getattr(args, "json_output", False):
        return False
    print_result(
        operation_result(
            operation,
            exit_code,
            dry_run=dry_run,
            plan=plan,
            data=data,
            warnings=warnings,
            blocked_by=blocked_by,
            recovery=recovery,
        )
    )
    return True


def write_plan(
    operation: str,
    changes: List[Dict[str, Any]],
    snapshot_targets: List[Path],
    validated_inputs: Optional[Dict[str, Any]] = None,
    warnings: Optional[List[str]] = None,
    blocked_by: Optional[List[str]] = None,
    recovery: Optional[List[str]] = None,
) -> Dict[str, Any]:
    return build_plan(
        operation,
        changes,
        snapshot_paths(snapshot_targets),
        validated_inputs=validated_inputs,
        warnings=warnings,
        blocked_by=blocked_by,
        recovery=recovery,
    )


def validate_apply_plan(args: argparse.Namespace, plan: Dict[str, Any]) -> None:
    if args.json_output and not args.plan_hash:
        raise ReferenceLibraryError("Machine-readable apply requires --plan-hash from the prior DryRun preview.")
    require_matching_plan(plan, args.plan_hash)


def start_transaction(root: Path, operation: str, plan: Dict[str, Any]) -> ReferenceTransaction:
    try:
        return ReferenceTransaction(root, operation, plan)
    except Exception as exc:
        raise ReferenceLibraryError(f"Unable to create Reference Library transaction record: {exc}") from exc


def transaction_data(
    data: Optional[Dict[str, Any]], transaction: ReferenceTransaction
) -> Dict[str, Any]:
    return {**(data or {}), "transaction": transaction.summary()}


def raise_transaction_failure(
    transaction: ReferenceTransaction,
    error: BaseException,
    recovery: Iterable[str],
) -> NoReturn:
    recovery_steps = [str(item) for item in recovery]
    try:
        transaction.fail(error, recovery_steps)
    except Exception as transaction_error:
        raise ReferenceLibraryError(
            f"{error}; transaction record update also failed: {transaction_error}",
            recovery=recovery_steps,
        ) from error
    raise ReferenceLibraryError(
        str(error),
        recovery=recovery_steps,
        transaction=transaction.summary(),
    ) from error


def command_configure(args: argparse.Namespace) -> int:
    root = library_root({"referenceRoot": args.root})
    path = config_path()
    existing: Dict[str, Any] = {}
    if path.exists():
        from reference_library.storage import read_json

        existing = read_json(path, "AWZ config")
        if existing.get("schemaVersion") not in (None, 1, SCHEMA_VERSION):
            raise ReferenceLibraryError(f"Unsupported AWZ config schemaVersion in {path}")
    data = {
        **default_config(),
        **existing,
        "schemaVersion": SCHEMA_VERSION,
        "referenceRoot": str(root),
        "defaultCloneDepth": args.depth,
        "networkPolicy": "explicit",
        "executionPolicy": "source-only",
    }
    plan = write_plan(
        "reference.configure",
        [
            {"kind": "ensure-layout", "target": str(root), "summary": "创建或验证 Reference Library 目录结构"},
            {"kind": "write-json", "target": str(path), "summary": "写入机器级 Reference Library 配置"},
        ],
        [path, root],
        {"root": str(root), "depth": args.depth},
    )
    if args.dry_run:
        if emit_json_result(args, "reference.configure", 0, dry_run=True, plan=plan, data={"config": data}):
            return 0
        print(f"DryRun: would write AWZ config: {path}")
        print(f"DryRun: would create reference layout: {root}")
        print("DryRun: would not clone or update repositories.")
        return 0
    validate_apply_plan(args, plan)
    transaction = start_transaction(root, "reference.configure", plan)
    try:
        transaction.begin_apply()
        ensure_library_layout(root)
        transaction.complete_action(0)
        write_json_atomic(path, data)
        transaction.complete_action(1)
        transaction.complete()
    except Exception as exc:
        raise_transaction_failure(
            transaction,
            exc,
            [
                f"Review the transaction record at {transaction.path}.",
                "Re-run configure --dry-run before retrying the operation.",
            ],
        )
    if emit_json_result(
        args,
        "reference.configure",
        0,
        dry_run=False,
        plan=plan,
        data=transaction_data({"config": data}, transaction),
    ):
        return 0
    print(f"Configured Reference Library: {root}")
    print(f"Config: {path}")
    print(f"Transaction: {transaction.path}")
    return 0


def command_add(args: argparse.Namespace) -> int:
    require_git()
    reference_id = validate_reference_id(args.id)
    category = validate_category(args.category)
    config, _, configured = load_config()
    root = library_root(config)
    destination = require_within(root / "repos" / Path(category) / reference_id, root, "Repository destination")
    metadata_path = catalog_path(root, reference_id)
    if destination.exists():
        raise ReferenceLibraryError(f"Reference destination already exists: {destination}")
    if metadata_path.exists():
        raise ReferenceLibraryError(f"Reference catalog already exists: {metadata_path}")

    source = args.url
    clone_source = source
    local_safe_directory: Optional[str] = None
    local_bundle = False
    local_source: Optional[Path] = None
    source_revision: Optional[str] = None
    if args.allow_local:
        local_source = resolved_path(source)
        if not local_source.exists():
            raise ReferenceLibraryError(f"Local source does not exist: {local_source}")
        local_bundle = local_source.is_file()
        clone_source = str(local_source) if local_bundle else local_source.as_uri()
        stored_url = validate_public_url(args.canonical_url) if args.canonical_url else clone_source
        if local_source.is_dir():
            local_safe_directory = (local_source / ".git").as_posix()
            source_top_level = run_git(["rev-parse", "--show-toplevel"], cwd=local_source).stdout.strip()
            if Path(source_top_level).resolve(strict=False) != local_source.resolve(strict=False):
                raise ReferenceLibraryError(f"Local source is not a standalone Git repository: {local_source}")
            source_revision = run_git(["rev-parse", "HEAD"], cwd=local_source).stdout.strip()
    else:
        stored_url = validate_public_url(source)
    license_url = validate_license_url(args.license_url) if args.license_url else None

    validated_inputs: Dict[str, Any] = {
        "id": reference_id,
        "name": args.name or reference_id,
        "repositoryUrl": sanitize_url(stored_url),
        "category": category,
        "depth": args.depth,
        "tags": split_values(args.tag),
        "readFirst": split_values(args.read_first),
        "useWhen": split_values(args.use_when),
        "avoidWhen": split_values(args.avoid_when),
        "licenseUrl": license_url,
        "allowLocal": bool(args.allow_local),
        "sourceRevision": source_revision,
    }
    snapshot_targets = [destination, metadata_path]
    if local_source is not None:
        snapshot_targets.append(local_source)

    plan = write_plan(
        "reference.add",
        [
            {"kind": "ensure-layout", "target": str(root), "summary": "创建或验证 Reference Library 目录结构"},
            {"kind": "git-clone", "target": str(destination), "summary": "clone 公开参考仓库，不执行其代码或 submodule"},
            {"kind": "write-json", "target": str(metadata_path), "summary": "写入 reference catalog"},
        ],
        snapshot_targets,
        validated_inputs,
    )
    if args.dry_run:
        if emit_json_result(
            args,
            "reference.add",
            0,
            dry_run=True,
            plan=plan,
            data={"id": reference_id, "destination": str(destination), "repositoryUrl": sanitize_url(stored_url)},
        ):
            return 0
        print(f"Reference root: {root} ({'configured' if configured else 'default'})")
        print(f"DryRun: would clone {sanitize_url(stored_url)}")
        print(f"DryRun: destination {destination}")
        print(f"DryRun: would write catalog {metadata_path}")
        print("DryRun: would not initialize submodules or execute repository code.")
        return 0

    validate_apply_plan(args, plan)
    if not args.json_output:
        print(f"Reference root: {root} ({'configured' if configured else 'default'})")
    transaction = start_transaction(root, "reference.add", plan)
    try:
        transaction.begin_apply()
        ensure_library_layout(root)
        transaction.complete_action(0)
        destination.parent.mkdir(parents=True, exist_ok=True)
        clone_arguments: List[str] = []
        if local_safe_directory:
            clone_arguments.extend(["-c", f"safe.directory={local_safe_directory}"])
        clone_arguments.append("clone")
        if not local_bundle:
            clone_arguments.extend(["--depth", str(args.depth)])
        clone_arguments.extend(["--no-recurse-submodules", clone_source, str(destination)])
        run_git(clone_arguments)
        transaction.complete_action(1)
        if args.canonical_url:
            run_git(["remote", "set-url", "origin", stored_url], cwd=destination)
        head = run_git(["rev-parse", "HEAD"], cwd=destination).stdout.strip()
        branch_process = run_git(["symbolic-ref", "--short", "-q", "HEAD"], cwd=destination, check=False)
        read_first = split_values(args.read_first) or default_read_first(destination)
        timestamp = datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
        metadata: Dict[str, Any] = {
            "schemaVersion": SCHEMA_VERSION,
            "id": reference_id,
            "name": args.name or reference_id,
            "repositoryUrl": sanitize_url(stored_url),
            "relativePath": destination.relative_to(root).as_posix(),
            "revision": head,
            "version": detect_version(destination),
            "branch": branch_process.stdout.strip() or "detached",
            "tags": validated_inputs["tags"],
            "trust": "source-only",
            "readFirst": read_first,
            "useWhen": validated_inputs["useWhen"],
            "avoidWhen": validated_inputs["avoidWhen"],
            "license": detect_license(destination),
            "licenseUrl": license_url,
            "notes": "",
            "source": {"kind": "public-git"},
            "createdAt": timestamp,
            "updatedAt": timestamp,
        }
        write_json_atomic(metadata_path, metadata)
        transaction.complete_action(2)
        transaction.complete()
    except Exception as exc:
        clone_preserved = destination.exists()
        message = (
            ReferenceLibraryError(f"Repository clone was preserved at {destination}, but the add operation failed: {exc}")
            if clone_preserved
            else exc
        )
        recovery = [
            f"Review the transaction record at {transaction.path}.",
            "Re-run add --dry-run before retrying the operation.",
        ]
        if clone_preserved:
            recovery.insert(1, f"Inspect the preserved repository at {destination}; do not delete it automatically.")
        raise_transaction_failure(transaction, message, recovery)

    if emit_json_result(
        args,
        "reference.add",
        0,
        dry_run=False,
        plan=plan,
        data=transaction_data(
            {"id": reference_id, "destination": str(destination), "revision": head},
            transaction,
        ),
    ):
        return 0
    print(f"Added reference {reference_id}: {destination}")
    print(f"Revision: {head}")
    print(f"Catalog: {metadata_path}")
    print(f"Transaction: {transaction.path}")
    return 0


def command_list(_: argparse.Namespace) -> int:
    config, path, configured = load_config()
    root = library_root(config)
    catalogs = load_catalogs(root)
    rows = []
    for reference_id, catalog in catalogs.items():
        state = repository_state(root, catalog)
        rows.append({"id": reference_id, "version": catalog.get("version") or "unknown", "state": state})
    if emit_json_result(_, "reference.list", 0, dry_run=False, data={"referenceRoot": str(root), "configured": configured, "references": rows}):
        return 0
    print(f"Reference root: {root} ({'configured' if configured else 'default'})")
    print(f"Config: {path}{'' if configured else ' (not written)'}")
    if not catalogs:
        print("No references registered.")
        return 0
    for row in rows:
        print(f"{row['id']}\t{row['state']['status']}\t{row['version']}\t{row['state']['path']}")
    return 0


def command_show(args: argparse.Namespace) -> int:
    reference_id = validate_reference_id(args.id)
    config, _, _ = load_config()
    root = library_root(config)
    data = load_catalogs(root).get(reference_id)
    if data is None:
        raise ReferenceLibraryError(f"reference catalog not found: {catalog_path(root, reference_id)}")
    data["state"] = repository_state(root, data)
    if emit_json_result(args, "reference.show", 0, dry_run=False, data={"reference": data}):
        return 0
    print(json.dumps(data, ensure_ascii=False, indent=2))
    return 0


def command_check_update(args: argparse.Namespace) -> int:
    """Inspect a reference repository and optionally compare its remote head.

    The command is worktree/catalog read-only. ``--remote`` first validates the
    branch with ``git ls-remote`` and fetches it into an AWZ-owned inspection
    ref, so comparison never checks out, merges or rewrites user branches.
    """

    require_git()
    reference_id = validate_reference_id(args.id)
    config, _, _ = load_config()
    root = library_root(config)
    catalogs = load_catalogs(root)
    catalog = catalogs.get(reference_id)
    if catalog is None:
        raise ReferenceLibraryError(f"Reference id is not registered: {reference_id}")
    state = repository_state(root, catalog)
    if state.get("status") in ("missing", "invalid", "error"):
        raise ReferenceLibraryError(
            f"Reference repository is not checkable: {reference_id}; "
            + "; ".join(str(item) for item in state.get("issues", []))
        )

    repo_path = Path(str(state["path"]))
    head = str(state.get("head") or run_git(["rev-parse", "HEAD"], cwd=repo_path).stdout.strip())
    branch = str(state.get("branch") or "detached")
    remote = str(state.get("remote") or "")
    result_data: Dict[str, Any] = {
        "id": reference_id,
        "path": str(repo_path),
        "head": head,
        "branch": branch,
        "remote": remote,
        "dirty": bool(state.get("dirty")),
        "catalogRevision": str(catalog.get("revision", "")),
        "remoteChecked": bool(args.remote),
        "status": "dirty" if state.get("dirty") else "up-to-date",
    }
    warnings: List[str] = []
    blocked_by: List[str] = []
    if state.get("dirty"):
        warnings.append("repository worktree is dirty; update would be blocked until changes are reviewed")
    if branch == "detached":
        warnings.append("repository HEAD is detached; fast-forward update would be blocked")

    if args.remote:
        if not remote:
            raise ReferenceLibraryError(f"Reference has no origin remote: {reference_id}")
        if branch == "detached":
            remote_ref = "HEAD"
            remote_process = run_git(["ls-remote", remote, remote_ref], cwd=repo_path)
        else:
            remote_ref = f"refs/heads/{branch}"
            remote_process = run_git(["ls-remote", remote, remote_ref], cwd=repo_path)
        remote_lines = [line.split() for line in remote_process.stdout.splitlines() if line.strip()]
        remote_head = remote_lines[0][0] if remote_lines else ""
        if not remote_head:
            blocked_by.append(f"remote branch is unavailable: {branch}")
            result_data.update({"remoteRef": remote_ref, "remoteHead": None, "status": "remote-missing"})
        else:
            if branch == "detached":
                result_data.update(
                    {
                        "remoteRef": remote_ref,
                        "remoteHead": remote_head,
                        "status": "detached",
                        "relation": "unknown",
                    }
                )
            else:
                inspection_ref = f"refs/awz/check-update/{reference_id}"
                run_git(
                    [
                        "fetch",
                        "--no-tags",
                        "--no-recurse-submodules",
                        "origin",
                        f"+{remote_ref}:{inspection_ref}",
                    ],
                    cwd=repo_path,
                )
                remote_head = run_git(["rev-parse", inspection_ref], cwd=repo_path).stdout.strip()
                result_data["inspectionRef"] = inspection_ref
                result_data.update({"remoteRef": remote_ref, "remoteHead": remote_head})
                if remote_head == head:
                    result_data["status"] = "up-to-date"
                    result_data.update({"behind": 0, "ahead": 0, "relation": "equal"})
                else:
                    behind = int(run_git(["rev-list", "--count", f"{head}..{remote_head}"], cwd=repo_path).stdout.strip() or "0")
                    ahead = int(run_git(["rev-list", "--count", f"{remote_head}..{head}"], cwd=repo_path).stdout.strip() or "0")
                    if ahead == 0:
                        relation = "fast-forward"
                        status = "update-available"
                    elif behind == 0:
                        relation = "remote-behind"
                        status = "local-ahead"
                    else:
                        relation = "diverged"
                        status = "diverged"
                    result_data.update({"behind": behind, "ahead": ahead, "relation": relation, "status": status})
                    if relation != "fast-forward":
                        blocked_by.append(f"remote and local history is not fast-forward compatible: {relation}")
        if state.get("dirty"):
            blocked_by.append("repository worktree is dirty")
        if branch == "detached":
            blocked_by.append("repository HEAD is detached")

    exit_code = 1 if blocked_by else 0
    if emit_json_result(
        args,
        "reference.check-update",
        exit_code,
        dry_run=False,
        data=result_data,
        warnings=warnings,
        blocked_by=blocked_by,
    ):
        return exit_code
    print(f"Reference: {reference_id}")
    print(f"Repository: {repo_path}")
    print(f"Local HEAD: {head}")
    print(f"Branch: {branch}")
    print(f"Worktree: {'dirty' if state.get('dirty') else 'clean'}")
    if args.remote:
        print(f"Remote HEAD: {result_data.get('remoteHead') or '-'}")
        print(f"Status: {result_data['status']}")
        if result_data.get("behind") is not None:
            print(f"Commits: behind {result_data['behind']}, ahead {result_data['ahead']}")
    else:
        print("Remote: not checked (pass --remote to compare without changing the repository)")
    for warning in warnings:
        print(f"Warning: {warning}")
    for blocker in blocked_by:
        print(f"Blocked: {blocker}")
    return exit_code


def command_update(args: argparse.Namespace) -> int:
    """Fast-forward a reference repository and refresh its catalog metadata."""

    require_git()
    reference_id = validate_reference_id(args.id)
    config, _, _ = load_config()
    root = library_root(config)
    catalogs = load_catalogs(root)
    catalog = catalogs.get(reference_id)
    if catalog is None:
        raise ReferenceLibraryError(f"Reference id is not registered: {reference_id}")
    state = repository_state(root, catalog)
    if state.get("status") in ("missing", "invalid", "error"):
        raise ReferenceLibraryError(
            f"Reference repository is not updateable: {reference_id}; "
            + "; ".join(str(item) for item in state.get("issues", []))
        )
    repo_path = Path(str(state["path"]))
    head = str(state.get("head") or run_git(["rev-parse", "HEAD"], cwd=repo_path).stdout.strip())
    branch = str(state.get("branch") or "detached")
    remote = str(state.get("remote") or "")
    blocked_by: List[str] = []
    warnings: List[str] = []
    if not remote:
        blocked_by.append("reference has no origin remote")
    if bool(state.get("dirty")):
        blocked_by.append("repository worktree is dirty")
    if branch == "detached":
        blocked_by.append("repository HEAD is detached")

    remote_ref = f"refs/heads/{branch}" if branch != "detached" else "HEAD"
    remote_head = ""
    inspection_ref = f"refs/awz/check-update/{reference_id}"
    if not blocked_by:
        remote_process = run_git(["ls-remote", remote, remote_ref], cwd=repo_path)
        remote_lines = [line.split() for line in remote_process.stdout.splitlines() if line.strip()]
        remote_head = remote_lines[0][0] if remote_lines else ""
        if not remote_head:
            blocked_by.append(f"remote branch is unavailable: {branch}")
        else:
            run_git(
                [
                    "fetch",
                    "--no-tags",
                    "--no-recurse-submodules",
                    "origin",
                    f"+{remote_ref}:{inspection_ref}",
                ],
                cwd=repo_path,
            )
            remote_head = run_git(["rev-parse", inspection_ref], cwd=repo_path).stdout.strip()
            ancestor = run_git(["merge-base", "--is-ancestor", head, remote_head], cwd=repo_path, check=False)
            if ancestor.returncode != 0:
                blocked_by.append("remote and local history is not fast-forward compatible")

    changes = [
        {"kind": "git-fetch", "target": str(repo_path), "summary": f"获取 origin/{branch} 到受控 inspection ref"},
        {"kind": "git-merge-ff-only", "target": str(repo_path), "summary": f"将 HEAD 从 {head[:12]} 快进到 {remote_head[:12] or '<unavailable>'}"},
        {"kind": "write-json", "target": str(catalog_path(root, reference_id)), "summary": "刷新 catalog revision、版本与更新时间"},
    ]
    plan = write_plan(
        "reference.update",
        changes,
        [catalog_path(root, reference_id), repo_path],
        {
            "id": reference_id,
            "branch": branch,
            "head": head,
            "remote": sanitize_url(remote),
            "remoteRef": remote_ref,
            "remoteHead": remote_head,
            "inspectionRef": inspection_ref,
        },
        warnings=warnings,
        blocked_by=blocked_by,
        recovery=[
            "Review the dirty or divergent repository before retrying update.",
            "Re-run update --dry-run after the repository state is intentionally changed.",
        ],
    )
    if args.dry_run:
        if emit_json_result(
            args,
            "reference.update",
            1 if blocked_by else 0,
            dry_run=True,
            plan=plan,
            data={
                "id": reference_id,
                "head": head,
                "remoteHead": remote_head or None,
                "status": "blocked" if blocked_by else ("up-to-date" if head == remote_head else "update-available"),
            },
        ):
            return 1 if blocked_by else 0
        print(f"Reference: {reference_id}")
        print(f"Local HEAD: {head}")
        print(f"Remote HEAD: {remote_head or '-'}")
        for blocker in blocked_by:
            print(f"Blocked: {blocker}")
        if not blocked_by and head == remote_head:
            print("Already up to date; no changes are required.")
        else:
            print("DryRun: would fast-forward the repository and refresh catalog metadata.")
        return 1 if blocked_by else 0
    if blocked_by:
        raise ReferenceLibraryError("Update blocked: " + "; ".join(blocked_by), recovery=plan["recovery"])
    validate_apply_plan(args, plan)
    transaction = start_transaction(root, "reference.update", plan)
    try:
        current_head = run_git(["rev-parse", "HEAD"], cwd=repo_path).stdout.strip()
        current_remote_head = run_git(["rev-parse", inspection_ref], cwd=repo_path).stdout.strip()
        if current_head != head or current_remote_head != remote_head:
            raise ReferenceLibraryError("Repository state changed after DryRun; re-run update --dry-run before applying.")
        transaction.begin_apply()
        if head != remote_head:
            run_git(["merge", "--ff-only", inspection_ref], cwd=repo_path)
        transaction.complete_action(0)
        updated_catalog = dict(catalog)
        updated_catalog["revision"] = remote_head
        updated_catalog["version"] = detect_version(repo_path)
        updated_catalog["license"] = detect_license(repo_path)
        updated_catalog["updatedAt"] = datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
        write_json_atomic(catalog_path(root, reference_id), updated_catalog)
        transaction.complete_action(1)
        transaction.complete_action(2)
        transaction.complete()
    except Exception as exc:
        recovery = [
            f"Review the transaction record at {transaction.path}.",
            "Do not reset or discard the repository; inspect HEAD and catalog revision.",
            "Re-run update --dry-run to reconcile the remaining catalog action.",
        ]
        raise_transaction_failure(transaction, exc, recovery)
    result_data = transaction_data(
        {"id": reference_id, "head": head, "remoteHead": remote_head, "updated": head != remote_head},
        transaction,
    )
    if emit_json_result(args, "reference.update", 0, dry_run=False, plan=plan, data=result_data):
        return 0
    print(f"Updated reference {reference_id}: {head[:12]} -> {remote_head[:12]}")
    print(f"Catalog: {catalog_path(root, reference_id)}")
    print(f"Transaction: {transaction.path}")
    return 0


def known_reference_mappings(config: Dict[str, Any], reference_id: str) -> List[Dict[str, Any]]:
    mappings: List[Dict[str, Any]] = []
    for value in config.get("knownProjects", []) or []:
        if not isinstance(value, str) or not value.strip():
            continue
        project = resolved_path(value)
        mapping_path = project_mapping_path(project)
        if not mapping_path.is_file():
            continue
        try:
            mapping = load_project_mapping(project)
        except ReferenceLibraryError:
            mappings.append({"project": str(project), "status": "invalid", "path": str(mapping_path)})
            continue
        for entry in mapping.get("references", []):
            if isinstance(entry, dict) and str(entry.get("id", "")) == reference_id:
                mappings.append(
                    {
                        "project": str(project),
                        "status": "mapped",
                        "required": bool(entry.get("required")),
                        "purpose": str(entry.get("purpose", "")),
                    }
                )
    return mappings


def command_unregister(args: argparse.Namespace) -> int:
    reference_id = validate_reference_id(args.id)
    config, _, _ = load_config()
    root = library_root(config)
    catalogs = load_catalogs(root)
    catalog = catalogs.get(reference_id)
    if catalog is None:
        raise ReferenceLibraryError(f"Reference id is not registered: {reference_id}")
    catalog_file = catalog_path(root, reference_id)
    repo_path = repo_path_from_catalog(root, catalog)
    mappings = known_reference_mappings(config, reference_id)
    blocked_by = [
        f"reference is still mapped in known project: {item['project']}"
        for item in mappings
        if item.get("status") == "mapped"
    ]
    warnings = [
        f"known project mapping could not be read: {item['project']}"
        for item in mappings
        if item.get("status") == "invalid"
    ]
    plan = write_plan(
        "reference.unregister",
        [{"kind": "remove-file", "target": str(catalog_file), "summary": "移除 catalog 登记并保留全局 clone"}],
        [catalog_file, repo_path],
        {"id": reference_id, "catalog": str(catalog_file), "repository": str(repo_path), "mappings": mappings},
        warnings=warnings,
        blocked_by=blocked_by,
        recovery=[
            "The repository clone is preserved and can be re-registered with the same id.",
            "Remove known project mappings, then re-run unregister --dry-run.",
        ],
    )
    if args.dry_run:
        exit_code = 1 if blocked_by else 0
        if emit_json_result(args, "reference.unregister", exit_code, dry_run=True, plan=plan, data={"id": reference_id, "repositoryPreserved": True}):
            return exit_code
        print(f"Reference: {reference_id}")
        print(f"DryRun: would remove catalog {catalog_file}")
        print(f"Repository preserved: {repo_path}")
        for blocker in blocked_by:
            print(f"Blocked: {blocker}")
        return exit_code
    if blocked_by:
        raise ReferenceLibraryError("Unregister blocked: " + "; ".join(blocked_by), recovery=plan["recovery"])
    validate_apply_plan(args, plan)
    transaction = start_transaction(root, "reference.unregister", plan)
    try:
        transaction.begin_apply()
        catalog_file.unlink()
        transaction.complete_action(0)
        transaction.complete()
    except Exception as exc:
        raise_transaction_failure(transaction, exc, [f"Review transaction record at {transaction.path}.", f"Repository remains preserved at {repo_path}."])
    data = transaction_data({"id": reference_id, "repositoryPreserved": True, "repository": str(repo_path)}, transaction)
    if emit_json_result(args, "reference.unregister", 0, dry_run=False, plan=plan, data=data):
        return 0
    print(f"Unregistered reference {reference_id}; repository preserved at {repo_path}")
    print(f"Transaction: {transaction.path}")
    return 0


def command_trash(args: argparse.Namespace) -> int:
    reference_id = validate_reference_id(args.id)
    config, _, _ = load_config()
    root = library_root(config)
    catalogs = load_catalogs(root)
    catalog = catalogs.get(reference_id)
    if catalog is None:
        raise ReferenceLibraryError(f"Reference id is not registered: {reference_id}")
    catalog_file = catalog_path(root, reference_id)
    repo_path = repo_path_from_catalog(root, catalog)
    mappings = known_reference_mappings(config, reference_id)
    blocked_by = [f"reference is still mapped in known project: {item['project']}" for item in mappings if item.get("status") == "mapped"]
    warnings = [f"known project mapping could not be read: {item['project']}" for item in mappings if item.get("status") == "invalid"]
    catalog_time = str(catalog.get("updatedAt") or catalog.get("createdAt") or "")
    stable_time = "".join(character for character in catalog_time if character.isalnum())
    if not stable_time:
        stable_time = f"legacy{str(catalog.get('revision') or 'unknown')[:12]}"
    trash_dir = require_within(root / "trash" / f"{stable_time}-{reference_id}", root, "Trash target")
    if trash_dir.exists():
        raise ReferenceLibraryError(f"Trash target already exists: {trash_dir}; retry after reviewing the existing manifest")
    trash_repo = trash_dir / "repo"
    trash_catalog = trash_dir / "catalog.json"
    manifest_path = trash_dir / "manifest.json"
    repo_state = repository_state(root, catalog)
    manifest = {
        "schemaVersion": 1,
        "id": reference_id,
        "state": "planned",
        "createdAt": datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z"),
        "original": {"catalog": str(catalog_file.relative_to(root).as_posix()), "repository": str(repo_path.relative_to(root).as_posix())},
        "catalog": catalog,
        "repositoryState": {"head": repo_state.get("head"), "dirty": bool(repo_state.get("dirty")), "status": repo_state.get("status")},
        "mappings": mappings,
    }
    plan = write_plan(
        "reference.trash",
        [
            {"kind": "ensure-layout", "target": str(trash_dir), "summary": "创建可恢复 trash 目录"},
            {"kind": "write-manifest", "target": str(manifest_path), "summary": "写入恢复 manifest"},
            {"kind": "move-repository", "target": str(trash_repo), "summary": "将 reference clone 移入 trash"},
            {"kind": "move-catalog", "target": str(trash_catalog), "summary": "将 catalog 快照移入 trash"},
        ],
        [catalog_file, repo_path, trash_dir],
        {"id": reference_id, "trash": str(trash_dir), "mappings": mappings, "dirty": bool(repo_state.get("dirty"))},
        warnings=warnings,
        blocked_by=blocked_by,
        recovery=[
            f"Restore from the manifest at {manifest_path} when the original targets are available.",
            "Trash preserves dirty changes; do not purge this entry until it is reviewed.",
        ],
    )
    if args.dry_run:
        exit_code = 1 if blocked_by else 0
        if emit_json_result(args, "reference.trash", exit_code, dry_run=True, plan=plan, data={"id": reference_id, "trash": str(trash_dir), "dirty": bool(repo_state.get("dirty"))}):
            return exit_code
        print(f"Reference: {reference_id}")
        print(f"DryRun: would move repository to {trash_repo}")
        print(f"DryRun: would move catalog to {trash_catalog}")
        for blocker in blocked_by:
            print(f"Blocked: {blocker}")
        return exit_code
    if blocked_by:
        raise ReferenceLibraryError("Trash blocked: " + "; ".join(blocked_by), recovery=plan["recovery"])
    validate_apply_plan(args, plan)
    transaction = start_transaction(root, "reference.trash", plan)
    try:
        transaction.begin_apply()
        trash_dir.mkdir(parents=True, exist_ok=True)
        write_json_atomic(manifest_path, manifest)
        transaction.complete_action(0)
        transaction.complete_action(1)
        if repo_path.exists():
            shutil.move(str(repo_path), str(trash_repo))
        transaction.complete_action(2)
        shutil.move(str(catalog_file), str(trash_catalog))
        manifest["state"] = "trashed"
        write_json_atomic(manifest_path, manifest)
        transaction.complete_action(3)
        transaction.complete()
    except Exception as exc:
        raise_transaction_failure(transaction, exc, [f"Review transaction record at {transaction.path}.", f"Inspect trash manifest at {manifest_path}.", "Do not delete or reset any preserved repository automatically."])
    data = transaction_data({"id": reference_id, "trash": str(trash_dir), "manifest": str(manifest_path), "dirtyPreserved": bool(repo_state.get("dirty"))}, transaction)
    if emit_json_result(args, "reference.trash", 0, dry_run=False, plan=plan, data=data):
        return 0
    print(f"Trashed reference {reference_id}: {trash_dir}")
    print(f"Manifest: {manifest_path}")
    print(f"Transaction: {transaction.path}")
    return 0


def command_restore(args: argparse.Namespace) -> int:
    trash_id = str(args.trash_id).strip()
    if not trash_id or trash_id in (".", "..") or any(separator in trash_id for separator in ("/", "\\")):
        raise ReferenceLibraryError("Trash id must be one safe directory name without path separators.")
    config, _, _ = load_config()
    root = library_root(config)
    trash_root = require_within(root / "trash", root, "Trash root")
    trash_dir = require_within(trash_root / trash_id, trash_root, "Trash entry")
    manifest_path = require_within(trash_dir / "manifest.json", trash_dir, "Trash manifest")
    manifest = read_json(manifest_path, "trash manifest")
    if manifest.get("schemaVersion") != 1 or manifest.get("state") != "trashed":
        raise ReferenceLibraryError(f"Trash manifest is not restorable: {manifest_path}")
    reference_id = validate_reference_id(str(manifest.get("id", "")))
    original = manifest.get("original")
    if not isinstance(original, dict):
        raise ReferenceLibraryError(f"Trash manifest has no original paths: {manifest_path}")
    catalog_snapshot = manifest.get("catalog")
    if not isinstance(catalog_snapshot, dict):
        raise ReferenceLibraryError(f"Trash manifest has no catalog snapshot: {manifest_path}")
    catalog_reference_id = validate_reference_id(str(catalog_snapshot.get("id", "")))
    if catalog_reference_id != reference_id:
        raise ReferenceLibraryError(f"Trash manifest id does not match its catalog snapshot: {manifest_path}")

    def restore_target(value: Any, label: str) -> Path:
        if not isinstance(value, str) or not value.strip():
            raise ReferenceLibraryError(f"Trash manifest {label} path is missing: {manifest_path}")
        relative = Path(value)
        if relative.is_absolute() or any(part in ("", ".", "..") for part in relative.parts):
            raise ReferenceLibraryError(f"Unsafe {label} path in trash manifest: {value}")
        return require_within(root / relative, root, f"Restore {label} target")

    catalog_target = restore_target(original.get("catalog"), "catalog")
    repo_target = restore_target(original.get("repository"), "repository")
    expected_catalog_target = catalog_path(root, reference_id)
    repositories_root = require_within(root / "repos", root, "Repository root")
    expected_repo_target = require_within(
        repo_path_from_catalog(root, catalog_snapshot), repositories_root, "Catalog repository target"
    )
    if expected_repo_target.name != reference_id:
        raise ReferenceLibraryError(f"Catalog repository target does not match reference id: {expected_repo_target}")
    if catalog_target != expected_catalog_target or repo_target != expected_repo_target:
        raise ReferenceLibraryError(
            f"Trash manifest original paths do not match canonical targets for {reference_id}: {manifest_path}"
        )
    trash_repo = require_within(trash_dir / "repo", trash_dir, "Trashed repository")
    trash_catalog = require_within(trash_dir / "catalog.json", trash_dir, "Trashed catalog")
    history_path = require_within(root / "logs" / "restores" / f"{trash_id}.json", root, "Restore history")
    blocked_by: List[str] = []
    if catalog_target.exists():
        blocked_by.append(f"restore catalog target already exists: {catalog_target}")
    if repo_target.exists():
        blocked_by.append(f"restore repository target already exists: {repo_target}")
    if history_path.exists():
        blocked_by.append(f"restore history already exists: {history_path}")
    if not trash_repo.is_dir():
        blocked_by.append(f"trashed repository is missing: {trash_repo}")
    if not trash_catalog.is_file():
        blocked_by.append(f"trashed catalog is missing: {trash_catalog}")
    elif read_json(trash_catalog, "trashed catalog") != catalog_snapshot:
        blocked_by.append(f"trashed catalog does not match the manifest snapshot: {trash_catalog}")
    allowed_names = {"repo", "catalog.json", "manifest.json"}
    unknown_entries = [item.name for item in trash_dir.iterdir() if item.name not in allowed_names]
    if unknown_entries:
        blocked_by.append("trash entry contains unknown files: " + ", ".join(sorted(unknown_entries)))
    archived_manifest = {
        **manifest,
        "state": "restored",
        "restoredAt": datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z"),
        "restoreTargets": {"catalog": str(catalog_target), "repository": str(repo_target)},
    }
    plan = write_plan(
        "reference.restore",
        [
            {"kind": "move-repository", "target": str(repo_target), "summary": "恢复 reference clone 到原路径"},
            {"kind": "move-catalog", "target": str(catalog_target), "summary": "恢复 catalog 到原路径"},
            {"kind": "write-manifest", "target": str(history_path), "summary": "归档 restored manifest"},
            {"kind": "remove-empty-trash", "target": str(trash_dir), "summary": "移除已恢复的空 trash 目录"},
        ],
        [trash_repo, trash_catalog, manifest_path, catalog_target, repo_target, history_path],
        {"trashId": trash_id, "id": reference_id, "catalogTarget": str(catalog_target), "repositoryTarget": str(repo_target)},
        blocked_by=blocked_by,
        recovery=[
            f"Inspect the trash manifest at {manifest_path} and restore history at {history_path}.",
            "Never overwrite existing catalog or repository targets; resolve conflicts and re-run restore --dry-run.",
        ],
    )
    if args.dry_run:
        exit_code = 1 if blocked_by else 0
        if emit_json_result(args, "reference.restore", exit_code, dry_run=True, plan=plan, data={"trashId": trash_id, "id": reference_id, "catalog": str(catalog_target), "repository": str(repo_target)}):
            return exit_code
        print(f"Trash id: {trash_id}")
        print(f"Repository target: {repo_target}")
        print(f"Catalog target: {catalog_target}")
        for blocker in blocked_by:
            print(f"Blocked: {blocker}")
        return exit_code
    if blocked_by:
        raise ReferenceLibraryError("Restore blocked: " + "; ".join(blocked_by), recovery=plan["recovery"])
    validate_apply_plan(args, plan)
    transaction = start_transaction(root, "reference.restore", plan)
    try:
        transaction.begin_apply()
        repo_target.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(trash_repo), str(repo_target))
        transaction.complete_action(0)
        catalog_target.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(trash_catalog), str(catalog_target))
        transaction.complete_action(1)
        write_json_atomic(history_path, archived_manifest)
        transaction.complete_action(2)
        manifest_path.unlink()
        trash_dir.rmdir()
        transaction.complete_action(3)
        transaction.complete()
    except Exception as exc:
        raise_transaction_failure(transaction, exc, [f"Review transaction record at {transaction.path}.", f"Inspect restore history at {history_path} and the original targets.", "Do not overwrite, reset or delete any partially restored repository."])
    data = transaction_data({"trashId": trash_id, "id": reference_id, "catalog": str(catalog_target), "repository": str(repo_target), "history": str(history_path)}, transaction)
    if emit_json_result(args, "reference.restore", 0, dry_run=False, plan=plan, data=data):
        return 0
    print(f"Restored reference {reference_id}: {repo_target}")
    print(f"Catalog: {catalog_target}")
    print(f"Restore history: {history_path}")
    print(f"Transaction: {transaction.path}")
    return 0


def command_map(args: argparse.Namespace) -> int:
    reference_id = validate_reference_id(args.id)
    project = require_project(args.project)
    config, _, _ = load_config()
    root = library_root(config)
    catalogs = load_catalogs(root)
    if reference_id not in catalogs:
        raise ReferenceLibraryError(f"Reference id is not registered: {reference_id}")
    mapping = load_project_mapping(project, allow_missing=True)
    references = mapping["references"]
    entry = next((item for item in references if isinstance(item, dict) and item.get("id") == reference_id), None)
    new_entry = {"id": reference_id, "purpose": args.purpose or "", "required": bool(args.required), "notes": ""}
    if entry is None:
        references.append(new_entry)
    else:
        entry.clear()
        entry.update(new_entry)
    references.sort(key=lambda item: str(item.get("id", "")))
    path = project_mapping_path(project)
    plan = write_plan(
        "reference.map",
        [{"kind": "write-json", "target": str(path), "summary": f"在项目中映射参考 {reference_id}"}],
        [path],
        {
            "project": str(project),
            "id": reference_id,
            "purpose": args.purpose or "",
            "required": bool(args.required),
        },
    )
    if args.dry_run:
        if emit_json_result(args, "reference.map", 0, dry_run=True, plan=plan, data={"mapping": mapping}):
            return 0
        print(f"DryRun: would map {reference_id} in {path}")
        return 0
    validate_apply_plan(args, plan)
    transaction = start_transaction(root, "reference.map", plan)
    try:
        transaction.begin_apply()
        write_json_atomic(path, mapping)
        transaction.complete_action(0)
        transaction.complete()
    except Exception as exc:
        raise_transaction_failure(
            transaction,
            exc,
            [
                f"Review the transaction record at {transaction.path}.",
                f"Inspect the project mapping at {path} before retrying.",
            ],
        )
    if emit_json_result(
        args,
        "reference.map",
        0,
        dry_run=False,
        plan=plan,
        data=transaction_data({"mapping": mapping}, transaction),
    ):
        return 0
    print(f"Mapped {reference_id}: {path}")
    print(f"Transaction: {transaction.path}")
    return 0


def command_unmap(args: argparse.Namespace) -> int:
    reference_id = validate_reference_id(args.id)
    project = require_project(args.project)
    config, _, _ = load_config()
    root = library_root(config)
    mapping = load_project_mapping(project)
    original = len(mapping["references"])
    mapping["references"] = [
        item for item in mapping["references"] if not (isinstance(item, dict) and item.get("id") == reference_id)
    ]
    if len(mapping["references"]) == original:
        raise ReferenceLibraryError(f"Reference id is not mapped in project: {reference_id}")
    path = project_mapping_path(project)
    plan = write_plan(
        "reference.unmap",
        [{"kind": "write-json", "target": str(path), "summary": f"从项目取消映射参考 {reference_id}"}],
        [path],
        {"project": str(project), "id": reference_id},
    )
    if args.dry_run:
        if emit_json_result(args, "reference.unmap", 0, dry_run=True, plan=plan, data={"mapping": mapping}):
            return 0
        print(f"DryRun: would unmap {reference_id} from {path}")
        return 0
    validate_apply_plan(args, plan)
    transaction = start_transaction(root, "reference.unmap", plan)
    try:
        transaction.begin_apply()
        write_json_atomic(path, mapping)
        transaction.complete_action(0)
        transaction.complete()
    except Exception as exc:
        raise_transaction_failure(
            transaction,
            exc,
            [
                f"Review the transaction record at {transaction.path}.",
                f"Inspect the project mapping at {path} before retrying.",
            ],
        )
    if emit_json_result(
        args,
        "reference.unmap",
        0,
        dry_run=False,
        plan=plan,
        data=transaction_data({"mapping": mapping}, transaction),
    ):
        return 0
    print(f"Unmapped {reference_id}; global clone was preserved.")
    print(f"Transaction: {transaction.path}")
    return 0


def command_context(args: argparse.Namespace) -> int:
    project = require_project(args.project)
    mapping = load_project_mapping(project)
    config, _, _ = load_config()
    root = library_root(config)
    catalogs = load_catalogs(root)
    content, required_unusable = context_markdown(project, root, mapping, catalogs)
    output = resolve_context_output(project, args.output)
    exit_code = 1 if required_unusable else 0
    plan = write_plan(
        "reference.context",
        [{"kind": "write-text", "target": str(output), "summary": "生成项目本地 Agent reference context"}],
        [output],
        {
            "project": str(project),
            "output": str(output),
            "contentSha256": hashlib.sha256(content.encode("utf-8")).hexdigest(),
        },
    )
    if args.dry_run:
        if emit_json_result(args, "reference.context", exit_code, dry_run=True, plan=plan, data={"output": str(output), "content": content}):
            return exit_code
        print(f"DryRun: would write reference context: {output}")
        print(content)
        return exit_code
    validate_apply_plan(args, plan)
    transaction = start_transaction(root, "reference.context", plan)
    try:
        transaction.begin_apply()
        write_text_atomic(output, content)
        transaction.complete_action(0)
        transaction.complete()
    except Exception as exc:
        raise_transaction_failure(
            transaction,
            exc,
            [
                f"Review the transaction record at {transaction.path}.",
                f"Inspect the generated context target at {output} before retrying.",
            ],
        )
    if emit_json_result(
        args,
        "reference.context",
        exit_code,
        dry_run=False,
        plan=plan,
        data=transaction_data({"output": str(output)}, transaction),
    ):
        return exit_code
    print(f"Wrote reference context: {output}")
    print(f"Transaction: {transaction.path}")
    return exit_code


def command_status(args: argparse.Namespace, strict: bool) -> int:
    config, path, configured = load_config()
    root = library_root(config)
    catalogs = load_catalogs(root)
    rows, has_errors = status_rows(root, catalogs)
    if strict and not root.is_dir():
        has_errors = True

    mapped_ids = []
    unresolved = []
    project_mapping_entries = []
    if args.project:
        project = require_project(args.project)
        mapping = load_project_mapping(project)
        for entry in mapping["references"]:
            if not isinstance(entry, dict):
                has_errors = True
                project_mapping_entries.append({
                    "id": "<invalid>",
                    "purpose": "",
                    "required": False,
                    "notes": "",
                    "status": "invalid",
                    "path": "<invalid>",
                    "issues": ["mapping entry must be an object"],
                })
                continue
            reference_id = str(entry.get("id", ""))
            mapped_ids.append(reference_id)
            catalog = catalogs.get(reference_id)
            mapping_state = {
                "id": reference_id,
                "purpose": str(entry.get("purpose", "")),
                "required": bool(entry.get("required")),
                "notes": str(entry.get("notes", "")),
            }
            if catalog is None:
                mapping_state.update({
                    "status": "unresolved",
                    "path": "<unresolved>",
                    "issues": ["reference catalog is not registered"],
                })
                unresolved.append(reference_id)
                if entry.get("required") or strict:
                    has_errors = True
            else:
                state = repository_state(root, catalog)
                mapping_state.update({
                    "status": state.get("status", "unknown"),
                    "path": state.get("path", "<unknown>"),
                    "issues": list(state.get("issues", [])),
                })
                if entry.get("required") and state.get("status") in ("missing", "invalid", "error"):
                    has_errors = True
            project_mapping_entries.append(mapping_state)
    exit_code = 1 if strict and has_errors else 0
    if emit_json_result(
        args,
        "reference.doctor" if strict else "reference.status",
        exit_code,
        dry_run=False,
        data={
            "configPath": str(path),
            "configured": configured,
            "referenceRoot": str(root),
            "rootExists": root.is_dir(),
            "references": rows,
            "projectMappings": mapped_ids,
            "projectMappingEntries": project_mapping_entries,
            "unresolved": unresolved,
        },
    ):
        return exit_code
    print(f"Config: {path}{'' if configured else ' (default, not written)'}")
    print(f"Reference root: {root}")
    print(f"Root exists: {str(root.is_dir()).lower()}")
    if not rows:
        print("References: 0")
    for state in rows:
        print(f"Reference {state['id']}: {state['status']} ({state['path']})")
        for issue in state.get("issues", []):
            print(f"  - {issue}")
    for reference_id in unresolved:
        print(f"Project reference {reference_id}: unresolved")
    if args.project:
        print(f"Project mappings: {len(mapped_ids)}")
    return exit_code


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="AWZ Reference Library")
    subparsers = parser.add_subparsers(dest="command", required=True)

    def add_contract_options(command: argparse.ArgumentParser, writable: bool = False) -> None:
        command.add_argument("--json", dest="json_output", action="store_true", help="Emit the stable machine-readable result contract.")
        if writable:
            command.add_argument("--plan-hash", help="Apply only when this matches the prior DryRun planHash.")

    configure = subparsers.add_parser("configure", help="Configure the machine-level reference root.")
    configure.add_argument("--root", required=True)
    configure.add_argument("--depth", type=int, default=1)
    configure.add_argument("--dry-run", action="store_true")
    add_contract_options(configure, writable=True)
    configure.set_defaults(handler=command_configure)

    add = subparsers.add_parser("add", help="Clone and register a public reference repository.")
    add.add_argument("--id", required=True)
    add.add_argument("--name")
    add.add_argument("--url", required=True)
    add.add_argument("--category", default="general")
    add.add_argument("--depth", type=int, default=1)
    add.add_argument("--tag", action="append")
    add.add_argument("--read-first", action="append")
    add.add_argument("--use-when", action="append")
    add.add_argument("--avoid-when", action="append")
    add.add_argument("--license-url")
    add.add_argument("--canonical-url", help=argparse.SUPPRESS)
    add.add_argument("--allow-local", action="store_true", help=argparse.SUPPRESS)
    add.add_argument("--dry-run", action="store_true")
    add_contract_options(add, writable=True)
    add.set_defaults(handler=command_add)

    list_parser = subparsers.add_parser("list", help="List registered references.")
    add_contract_options(list_parser)
    list_parser.set_defaults(handler=command_list)

    show = subparsers.add_parser("show", help="Show one reference catalog and local state.")
    show.add_argument("--id", required=True)
    add_contract_options(show)
    show.set_defaults(handler=command_show)

    check_update = subparsers.add_parser("check-update", help="Compare a reference repository with its origin without changing it.")
    check_update.add_argument("--id", required=True)
    check_update.add_argument("--remote", action="store_true", help="Contact origin (git ls-remote, then fetch into refs/awz/check-update/<id>); worktree, branch and catalog stay unchanged.")
    add_contract_options(check_update)
    check_update.set_defaults(handler=command_check_update)

    update = subparsers.add_parser("update", help="Fast-forward a reference repository and refresh its catalog.")
    update.add_argument("--id", required=True)
    update.add_argument("--dry-run", action="store_true", help="Preview remote fast-forward without changing the worktree.")
    add_contract_options(update, writable=True)
    update.set_defaults(handler=command_update)

    for name, handler in (("unregister", command_unregister), ("trash", command_trash)):
        lifecycle = subparsers.add_parser(name, help=f"{name.title()} a reference with a recoverable plan.")
        lifecycle.add_argument("--id", required=True)
        lifecycle.add_argument("--dry-run", action="store_true")
        add_contract_options(lifecycle, writable=True)
        lifecycle.set_defaults(handler=handler)

    restore = subparsers.add_parser("restore", help="Restore one trash entry without overwriting existing targets.")
    restore.add_argument("--trash-id", required=True)
    restore.add_argument("--dry-run", action="store_true")
    add_contract_options(restore, writable=True)
    restore.set_defaults(handler=command_restore)

    for name, handler in (("map", command_map), ("unmap", command_unmap)):
        command = subparsers.add_parser(name, help=f"{name.title()} a project reference.")
        command.add_argument("--project", required=True)
        command.add_argument("--id", required=True)
        if name == "map":
            command.add_argument("--purpose", default="")
            command.add_argument("--required", action="store_true")
        command.add_argument("--dry-run", action="store_true")
        add_contract_options(command, writable=True)
        command.set_defaults(handler=handler)

    context = subparsers.add_parser("context", help="Generate project-local AI reference context.")
    context.add_argument("--project", required=True)
    context.add_argument("--output")
    context.add_argument("--dry-run", action="store_true")
    add_contract_options(context, writable=True)
    context.set_defaults(handler=command_context)

    status = subparsers.add_parser("status", help="Show offline reference state.")
    status.add_argument("--project")
    add_contract_options(status)
    status.set_defaults(handler=lambda args: command_status(args, strict=False))

    doctor = subparsers.add_parser("doctor", help="Run strict offline validation.")
    doctor.add_argument("--project")
    add_contract_options(doctor)
    doctor.set_defaults(handler=lambda args: command_status(args, strict=True))
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        if hasattr(args, "depth") and args.depth < 1:
            raise ReferenceLibraryError("Clone depth must be at least 1.")
        return int(args.handler(args) or 0)
    except ReferenceLibraryError as error:
        if not getattr(args, "json_output", False):
            raise
        data = {"transaction": error.transaction} if error.transaction else {}
        print_result(
            operation_result(
                f"reference.{args.command}",
                1,
                dry_run=bool(getattr(args, "dry_run", False)),
                data=data,
                blocked_by=[str(error)],
                recovery=error.recovery,
            )
        )
        return 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ReferenceLibraryError as error:
        write_stderr(str(error))
        if error.transaction:
            write_stderr(f"Transaction: {error.transaction.get('path', '<unknown>')}")
        for recovery_step in error.recovery:
            write_stderr(f"Recovery: {recovery_step}")
        raise SystemExit(1)
