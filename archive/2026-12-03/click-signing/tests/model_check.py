"""Independent finite explorer; not a Lean, Quint or TLC execution."""
from dataclasses import dataclass, replace
from collections import deque
from itertools import product
@dataclass(frozen=True)
class S:
 clicked:bool=False; expected:int=0; governance:bool=False
 prepared:bool=False; actual:int=0; fresh:bool=True; confirmed:bool=False
 signed:int=0; bad:bool=False; appended:int=0; settled:bool=False

def gates(s):
 return {'click':s.clicked,'prepare':s.prepared,'match':s.expected==s.actual,'fresh':s.fresh,
         'confirmation':not s.governance or s.confirmed,'once':s.signed==0,'unsettled':not s.settled}

def transitions(s,mutant=None):
 yield 'prefill',s; yield 'duplicate',s
 for c,g in product(range(2),(False,True)):
  yield f'click({c},{g})',replace(s,clicked=True,expected=c,governance=g) if not s.clicked and not s.settled else s
 for c in range(2):
  yield f'prepare({c})',replace(s,prepared=True,actual=c) if not s.prepared and not s.settled and s.signed==0 else s
 yield 'invalidate',replace(s,fresh=False)
 yield 'confirm',replace(s,confirmed=True) if s.clicked and s.prepared and s.governance and not s.settled else s
 yield 'cancel',replace(s,settled=True)
 g=gates(s)
 yield 'sign',replace(s,signed=s.signed+1,bad=s.bad or not all(g.values())) if all(v for k,v in g.items() if k!=mutant) else s
 yield 'admit',replace(s,appended=1,settled=True) if s.signed==1 and not s.settled else s
 yield 'refuse',replace(s,settled=True) if s.signed==1 and not s.settled else s

def safe(s):return s.signed<=1 and not s.bad and s.appended<=s.signed

def explore(mutant=None):
 start=S(); todo=deque([(start,())]); seen={start}; edges=0; witnesses={}
 while todo:
  s,p=todo.popleft()
  if not safe(s):return len(seen),edges,p,witnesses
  if s.appended: witnesses.setdefault('admit',p)
  if s.signed and s.settled and not s.appended: witnesses.setdefault('signed_unrecorded',p)
  if s.signed and s.governance and s.confirmed: witnesses.setdefault('governance',p)
  for a,t in transitions(s,mutant):
   edges+=1
   if t not in seen:seen.add(t);todo.append((t,p+(a,)))
 return len(seen),edges,None,witnesses
if __name__=='__main__':
 n,e,b,w=explore();assert b is None and len(w)==3
 print(f'Guarded: {n} states, {e} labelled transitions, no invariant failure')
 for k,p in w.items(): print('Witness',k,':',' -> '.join(p))
 for m in gates(S()):
  n,e,b,w=explore(m);assert b is not None,m
  print('Killed',m,':',' -> '.join(b))
