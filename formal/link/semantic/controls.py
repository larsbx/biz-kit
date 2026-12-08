#!/usr/bin/env python3
"""Independent finite controls, NOT a Lean execution or a source parser.
Source-style models use sets/records; twin-style models use bitsets/tuples.
No committed trace fixture is used. Run with Python 3.11+.
"""
from dataclasses import dataclass, replace
from itertools import product
from collections import deque
import json


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def subsets(n):
    return [frozenset(i for i in range(n) if mask & (1 << i)) for mask in range(1 << n)]


def bits(s):
    return sum(1 << i for i in s)


@dataclass(frozen=True)
class Chat:
    at: int | None
    exp: frozenset
    snap: bool
    slots: frozenset
    parent: int | str
    lost: bool


def chat_init():
    return Chat(None, frozenset(), True, frozenset(), 'tile', False)


def chat_actions(n):
    return [(a, p) for a in ('expand', 'collapse', 'ask') for p in range(n)] + [
        (a, None) for a in ('dock', 'without', 'with')]


def chat_source(s, action, bugs):
    a, p = action
    lookup, early = bugs
    at, exp, snap = s.at, s.exp, s.snap
    if a == 'expand':
        if not snap or p in exp: return None
        exp = exp | {p}
    elif a == 'collapse':
        if not snap or p not in exp: return None
        exp = exp - {p}
        if at == p: at = None
    elif a == 'ask':
        if not snap or p not in exp: return None
        at = p
    elif a == 'dock':
        if not isinstance(s.parent, int): return None
        at = None
    else:
        snap = a == 'with'
    rebuilt = snap or not early
    detached = 'detached' if rebuilt and isinstance(s.parent, int) else s.parent
    new_slots = s.slots if not rebuilt else frozenset({at} if snap and at in exp else ())
    home = at if at in new_slots else 'tile'
    found = not (lookup and detached == 'detached')
    return Chat(at, exp, snap, new_slots, home if found else detached, s.lost or not found)


def chat_encode(s):
    return s.at, bits(s.exp), s.snap, bits(s.slots), s.parent, s.lost


def chat_twin(s, action, bugs):
    at, exp, snap, slots, parent, lost = s
    a, p = action
    bit = 0 if p is None else 1 << p
    guard = {'expand': snap and not exp & bit, 'collapse': snap and bool(exp & bit),
             'ask': snap and bool(exp & bit), 'dock': isinstance(parent, int),
             'without': True, 'with': True}[a]
    if not guard: return None
    target = p if a == 'ask' else None if a == 'dock' or (a == 'collapse' and at == p) else at
    expanded = exp | bit if a == 'expand' else exp & ~bit if a == 'collapse' else exp
    snapshot = False if a == 'without' else True if a == 'with' else snap
    rebuilt = snapshot or not bugs[1]
    torn = 'detached' if rebuilt and isinstance(parent, int) else parent
    sb = ((1 << target) & expanded) if target is not None and snapshot else 0
    newslots = sb if rebuilt else slots
    placed = target if target is not None and newslots & (1 << target) else 'tile'
    found = not (bugs[0] and torn == 'detached')
    return target, expanded, snapshot, newslots, placed if found else torn, lost or not found


def chat_safe(s):
    return (not s.lost and s.parent != 'detached' and s.slots <= {s.at}
            and s.parent == (s.at if s.at in s.slots else 'tile'))


def goal(s, p):
    return s.parent == p or s.at != p or p not in s.exp


def reachable(init, actions, step):
    visited = {init}
    q = deque([init])
    while q:
        s = q.popleft()
        for a in actions:
            t = step(s, a)
            if t is not None and t not in visited:
                visited.add(t); q.append(t)
    return visited


def chat_checks():
    reports = []
    for n in range(4):
        acts = chat_actions(n)
        count = 0; enabled = 0; progress = 0
        for raw in product([None, *range(n)], subsets(n), (False, True), subsets(n),
                           ['tile', 'detached', *range(n)], (False, True)):
            s = Chat(*raw)
            for bugs in product((False, True), repeat=2):
                for a in acts:
                    t = chat_source(s, a, bugs)
                    e = chat_twin(chat_encode(s), a, bugs)
                    require(e == (None if t is None else chat_encode(t)), ('chat mismatch', s, a, bugs))
                    count += 1; enabled += t is not None
            for p in range(n):
                if not goal(s, p):
                    t = chat_source(s, ('with', None), (False, False))
                    require(t != s and goal(t, p), ('progress', s, p))
                    progress += 1
        reach = reachable(chat_init(), acts, lambda s,a: chat_source(s,a,(False,False)))
        require(all(chat_safe(s) for s in reach), 'fixed safety')
        for bugs in [(True,False),(False,True)]:
            if n:
                bad = reachable(chat_init(), acts, lambda s,a: chat_source(s,a,bugs))
                require(any(not chat_safe(s) for s in bad), ('missing bug witness', bugs))
        reports.append(dict(places=n, all_state_action_bug_comparisons=count,
                            enabled_transitions=enabled, pending_progress_checks=progress,
                            fixed_reachable_states=len(reach)))
    init=chat_init(); s=init
    for a in [('expand',0),('ask',0),('without',None)]:
        s=chat_source(s,a,(False,False))
    require(s.at==0 and 0 in s.exp and not s.snap and not goal(s,0), 'waiting witness')
    # The lasso with constant suffix at s is a valid [][Next]_vars behavior.
    # It fails Returns, and violates WF because refresh is continuously enabled and never occurs.
    resumed = chat_source(s,('with',None),(False,False))
    require(resumed != s and goal(resumed,0), 'unfair lasso')
    require(chat_source(init,('with',None),(False,False)) == init, 'healthy stutter fairness')
    # Arbitrarily many finite stutters need not count toward an occurrence.
    for k in [0,1,2,31,256]:
        path=[s]*(k+1)+[resumed]
        require(all(x==y for x,y in zip(path[:k],path[1:k+1])), 'stutter')
        require(path[-2]!=path[-1] and goal(path[-1],0), 'fair progress')
    require(chat_source(init,('with',None),(False,False)) != chat_source(init,('without',None),(False,False)), 'substitution undetected')
    return dict(by_places=reports, unfair_lasso_refuted=True, healthy_stutter_fair=True,
                finite_stutter_lengths=[0,1,2,31,256], refresh_substitution_detected=True)


# source-like Quint records, named sets and actual integer arithmetic
@dataclass(frozen=True)
class Answer:
    active: bool = False
    who: int = 0
    sel: int = 0
    seen: frozenset = frozenset()
    rounds: int = 0


@dataclass(frozen=True)
class Q:
    live: frozenset = frozenset({0,1})
    answer: Answer = Answer()
    shown: frozenset = frozenset()
    prefilled: frozenset = frozenset()
    appended: int = 0
    leaked: bool = False
    unverified: bool = False
    stale: bool = False
    unsigned: bool = False
    refused: bool = False


def q_actions():
    return ([('ask',p,w) for p,w in product(range(2),repeat=2)] +
            [('tool',w) for w in range(2)] + [('finish',s) for s in subsets(2)] +
            [('revoke',p) for p in range(2)] + [('prefill',t) for t in range(2)] +
            [('sign',p,t) for p,t in product(range(2),repeat=2)])


def q_source(s, action, g):
    a,*args=action; v=s.answer
    if a=='ask':
        p,w=args
        if v.active or p not in s.live: return None
        return replace(s, answer=Answer(True,p,w)), 'ask' if p==w else 'ask_unreadable'
    if a=='tool':
        if not v.active or v.rounds>=3: return None
        w=args[0]; used=v.sel if g else w
        grant=(v.who==used and v.who in s.live) if g else True
        label='tool_denied_session' if v.who not in s.live else 'tool_granted' if v.who==v.sel else 'tool_denied_acl'
        return replace(s, answer=replace(v,rounds=v.rounds+1,seen=v.seen|{used} if grant else v.seen),
                       leaked=s.leaked or (grant and (used!=v.sel or v.who!=used)), refused=s.refused or not grant), label
    if a=='finish':
        if not v.active: return None
        ids=args[0]; release=(ids<=v.seen and v.who in s.live) if g else True
        label='finish_refused_unverified' if not ids<=v.seen else 'finish_refused_session' if v.who not in s.live else 'finish_released_empty' if not ids else 'finish_released'
        return replace(s,answer=replace(v,active=False),shown=s.shown|ids if release else s.shown,
                       unverified=s.unverified or (release and not ids<=v.seen), stale=s.stale or (release and v.who not in s.live),refused=s.refused or not release),label
    if a=='revoke':
        p=args[0]
        return replace(s,live=s.live-{p}), 'revoke_mid_answer' if v.active and v.who==p else 'revoke'
    if a=='prefill':
        t=args[0]
        if t not in s.shown:return None
        return replace(s,prefilled=s.prefilled|{t},appended=s.appended+(not g),unsigned=s.unsigned or not g),'prefill'
    p,t=args
    if p not in s.live or t not in s.prefilled or p!=t:return None
    return replace(s,appended=s.appended+1,prefilled=s.prefilled-{t}),'sign'


def q_encode(s):
    v=s.answer
    return (bits(s.live),v.active,v.who,v.sel,bits(v.seen),v.rounds,bits(s.shown),bits(s.prefilled),s.appended,s.leaked,s.unverified,s.stale,s.unsigned,s.refused)


def q_twin(s, action, g):
    live,active,who,sel,seen,r,shown,pre,app,leak,unv,stale,uns,ref=s
    a,*args=action
    if a=='ask':
        p,w=args
        if active or not (live>>p)&1: return None
        active,who,sel,seen,r=True,p,w,0,0
    elif a=='tool':
        if not active or not r<3: return None
        u=sel if g else args[0]; grant=(who==u and bool((live>>who)&1)) if g else True
        r+=1
        if grant:seen|=1<<u
        leak=leak or (grant and (u!=sel or who!=u)); ref=ref or not grant
    elif a=='finish':
        if not active:return None
        ids=bits(args[0]); sub=not bool(ids&~seen); session=bool((live>>who)&1)
        release=(sub and session) if g else True
        active=False
        if release: shown|=ids
        unv=unv or (release and not sub); stale=stale or (release and not session); ref=ref or not release
    elif a=='revoke':live&=~(1<<args[0])
    elif a=='prefill':
        b=1<<args[0]
        if not shown&b:return None
        pre|=b;app+=not g;uns=uns or not g
    else:
        p,t=args;b=1<<t
        if not live&(1<<p) or not pre&b or p!=t:return None
        app+=1;pre&=~b
    return live,active,who,sel,seen,r,shown,pre,app,leak,unv,stale,uns,ref


def q_safe(s):
    return not any([s.leaked,s.unverified,s.stale,s.unsigned]) and s.answer.rounds<=3


def q_checks():
    actions=q_actions(); reports=[]
    for g in (True,False):
        seen={Q()}; todo=deque(seen); checks=0; edges=0; labels=set(); bad=0; witness=0
        while todo:
            s=todo.popleft(); bad+=not q_safe(s); witness+=s.appended>0
            for a in actions:
                # Explore the finite quotient appended=0 versus appended>0.
                # Compare exact counter values for two representatives of positive class.
                for test in ([s,replace(s,appended=10**30)] if s.appended else [s]):
                    src=q_source(test,a,g); twin=q_twin(q_encode(test),a,g)
                    require(twin==(None if src is None else q_encode(src[0])), ('assistant mismatch',test,a,g))
                    checks+=1
                out=q_source(s,a,g)
                if out is None:continue
                edges+=1; t,label=out; labels.add(label)
                t=replace(t,appended=int(t.appended>0))
                if t not in seen:seen.add(t);todo.append(t)
        require((bad==0 if g else bad>0) and witness>0, ('assistant safety/witness',g,bad,witness))
        reports.append(dict(guarded=g,reachable_counter_quotient_states=len(seen),enabled_edges=edges,
                            exact_comparisons=checks,violating_quotient_states=bad,positive_append_states=witness,
                            labels=sorted(labels)))
    s=q_source(Q(),('ask',0,0),True)[0]
    good=q_source(s,('tool',1),True)[0]; bad=q_source(s,('tool',1),False)[0]
    require(not good.leaked and bad.leaked,'workspace substitution undetected')
    return dict(by_guarded=reports,workspace_substitution_detected=True)


if __name__=='__main__':
    print(json.dumps({'scope':'independent Python models; not Lean, TLC or Quint execution',
                      'chat':chat_checks(),'assistant':q_checks()},indent=2))
