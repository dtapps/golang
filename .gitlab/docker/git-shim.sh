#!/bin/sh
# git 包装：运行时只在 GitLab CI 容器里按开关放开 safe.directory。
#
# 工作区由 runner 以 bind mount 挂进容器，属主与容器内进程的用户不一致时，git
# 2.35.2+ 会以 dubious ownership 拒绝操作。判断必须发生在运行时，而且不能挂在镜像
# ENTRYPOINT 上（runner 与用户调用方式是否覆盖 ENTRYPOINT 不可控），所以放在 git
# 前面：实际调用 git 时才知道要不要放开。
#
# 默认不执行：必须显式给 GIT_SHIM_SAFE_DIRECTORY=true，并且 CI=true 且
# GITLAB_CI=true（GitLab CI 自动带后两个变量）才写系统级配置；
# 写不进去（如非 root）回退 --global。其余情况只多一次透传，git 行为不变。
#
# 登记结果打到 stderr、每容器只打一次（用 /tmp 标记文件）：流水线日志里能直接看出有没
# 有生效，又不会刷屏。不能打 stdout，否则会混进 `git rev-parse` 这类被捕获的输出。
if [ "${GIT_SHIM_SAFE_DIRECTORY:-}" = "true" ] \
  && [ "${CI:-}" = "true" ] \
  && [ "${GITLAB_CI:-}" = "true" ]; then
  if /usr/bin/git config --system --replace-all safe.directory '*' 2>/dev/null; then
    _scope=system
  elif /usr/bin/git config --global --replace-all safe.directory '*' 2>/dev/null; then
    _scope=global
  else
    _scope=""
  fi
  if [ -z "${_scope}" ]; then
    echo "git-shim: 未能写入 safe.directory（system 与 global 都不可写）" >&2
  elif [ ! -e /tmp/.git-shim-gitlab.log ]; then
    _head="$(/usr/bin/git rev-parse --short HEAD 2>/dev/null || true)"
    if [ -n "${_head}" ]; then
      echo "git-shim: 已登记 safe.directory '*'（${_scope}），当前仓库 HEAD=${_head}" >&2
    else
      echo "git-shim: 已登记 safe.directory '*'（${_scope}）" >&2
    fi
    : > /tmp/.git-shim-gitlab.log 2>/dev/null || true
  fi
fi
exec /usr/bin/git "$@"