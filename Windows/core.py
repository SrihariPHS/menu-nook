"""Local command parsing. No shell, scripts or arbitrary expression evaluation."""
import ast,operator,re,math
from urllib.parse import urlparse

OPS={ast.Add:operator.add,ast.Sub:operator.sub,ast.Div:operator.truediv,ast.Mult:operator.mul,ast.Mod:operator.mod}
def calculate(text):
    if len(text)>100 or not re.fullmatch(r'[0-9. (+*/%)-]+',text):raise ValueError()
    def visit(node):
        if isinstance(node,ast.Constant) and type(node.value) in (float,int):return float(node.value)
        if isinstance(node,ast.UnaryOp) and isinstance(node.op,(ast.USub,ast.UAdd)):
            return visit(node.operand)*(-1 if isinstance(node.op,ast.USub) else 1)
        if isinstance(node,ast.BinOp) and type(node.op) in OPS:
            return OPS[type(node.op)](visit(node.left),visit(node.right))
        raise ValueError()
    result=visit(ast.parse(text,mode='eval').body)
    if not math.isfinite(result):raise ValueError()
    return format(result,'.12g')

def duration(text):
    match=re.fullmatch(r'(?i)(?:timer +)?(\d{1,5})\s*(s|sec|seconds?|m|min|minutes?|h|hours?)',text)
    if not match:return None
    seconds=int(match[1])*dict(s=1,m=60,h=3600)[match[2].lower()[0]]
    if not 1<=seconds<=86400:raise ValueError('Choose between 1 second and 24 hours.')
    return seconds

def command(text):
    text=text.strip()
    if not text:return 'home',''
    seconds=duration(text)
    if seconds:return 'timer',seconds
    verb,_,body=text.partition(' ')
    if verb.lower() in ('todo','note','flick','open','search'):return verb.lower(),body.strip()
    if re.fullmatch(r'[0-9. (+*/%×÷)-]+',text):return 'result',calculate(text.replace('×','*').replace('÷','/'))
    if urlparse(text).scheme=='https' and urlparse(text).hostname:return 'web',text
    return 'open',text
