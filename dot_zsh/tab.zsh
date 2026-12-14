user-complete () {
  if [[ -n $BUFFER ]] ; then
    # zle expand-or-complete
    zle fzf-tab-complete
  else
    BUFFER="cd "
    zle end-of-line
    # zle expand-or-complete
    zle fzf-tab-complete
  fi
}
zle -N user-complete

function expand-dots() {
    local MATCH
    if [[ $LBUFFER =~ '\.\.\.+' ]]; then
        LBUFFER=$LBUFFER:fs%\.\.\.%../..%
    fi
}

function expand-dots-then-expand-or-complete() {
    zle expand-dots
    zle user-complete
    # zle expand-or-complete
}

function expand-dots-then-accept-line() {
    zle expand-dots
    zle accept-line
}

zle -N expand-dots
zle -N expand-dots-then-expand-or-complete
zle -N expand-dots-then-accept-line
# Bind Tab only after fzf-tab has enabled (it is deferred). fzf-tab records whatever
# ^I is bound to as its fallback widget; binding ours first makes fzf-tab-complete
# call back into us forever ("maximum nested function level reached").
if (( $+functions[zsh-defer] )); then
    zsh-defer bindkey '^I' expand-dots-then-expand-or-complete
else
    bindkey '^I' expand-dots-then-expand-or-complete
fi
# bindkey '^R' mcfly-history-widget
# bindkey '^M' expand-dots-then-accept-line


deja-fzf-pick() {
  local candidates selection
  candidates=$(
    deja query --buffer "$BUFFER" --dir "$PWD" \
               --prev "${history[$((HISTCMD-1))]}" --json 2>/dev/null |
      jq -r '[.suggestion, (.alternatives // [])[]]
             | map(select(. != null and . != ""))
             | reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end)
             | .[]' 2>/dev/null
  )
  if [[ -n $candidates ]]; then
    selection=$(print -r -- "$candidates" |
      fzf --height=40% --reverse --no-sort --prompt='deja> ' --bind=tab:accept)
    [[ -n $selection ]] && { BUFFER=$selection; CURSOR=$#BUFFER; }
  fi
  zle reset-prompt
}
zle -N deja-fzf-pick
bindkey '^[[1;2C' deja-fzf-pick

