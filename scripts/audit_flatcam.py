import ast,json,pathlib,re
root=pathlib.Path(__file__).resolve().parent.parent/'flatcam'
out=pathlib.Path(__file__).resolve().parent.parent/'audit'
files=[]
entries=[]
for folder in ['appPlugins','appEditors','appGUI/preferences','tclCommands','appObjects','preprocessors','appParsers']:
    entries += [(p,folder) for p in sorted((root/folder).rglob('*.py')) if p.name!='__init__.py']
entries += [(p,'core') for p in sorted(root.glob('*.py'))]
entries += [(root/'appGUI/MainGUI.py','appGUI'),(root/'appGUI/GUIElements.py','appGUI')]
for p,folder in entries:
    text=p.read_text(errors='replace')
    try:tree=ast.parse(text)
    except SyntaxError:continue
    methods=[{'name':n.name,'line':n.lineno} for n in ast.walk(tree) if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))]
    classes=[{'name':n.name,'line':n.lineno} for n in ast.walk(tree) if isinstance(n,ast.ClassDef)]
    controls=[];tooltips=[];aliases=[];labels=[]
    for n in ast.walk(tree):
        if isinstance(n,ast.Call):
            fn=ast.unparse(n.func)
            if fn.endswith('setToolTip'):
                strings=[x.value for x in ast.walk(n) if isinstance(x,ast.Constant) and isinstance(x.value,str)]
                tooltips.append({'target':fn,'line':n.lineno,'text':' '.join(strings)})
            if fn.split('.')[-1] in ['FCButton','FCLabel','FCCheckBox','RadioSet','FCComboBox','FCDoubleSpinner','FCSpinner','FCEntry','QAction']:
                controls.append({'type':fn,'line':n.lineno,'text':' '.join(x.value for x in ast.walk(n) if isinstance(x,ast.Constant) and isinstance(x.value,str))})
        if isinstance(n,ast.Assign):
            for target in n.targets:
                key=ast.unparse(target)
                if key.endswith('pluginName'):
                    labels += [x.value for x in ast.walk(n.value) if isinstance(x,ast.Constant) and isinstance(x.value,str)]
                if key=='aliases':
                    try:aliases=ast.literal_eval(n.value)
                    except:pass
    files.append(dict(path=str(p.relative_to(root)),category=folder,lines=len(text.splitlines()),classes=classes,methods=methods,controls=controls,tooltips=tooltips,aliases=aliases,labels=labels,status='code geïnventariseerd; niet volledig functioneel getest'))
menu=root/'appGUI/MainGUI.py';tree=ast.parse(menu.read_text());actions=[]
for n in ast.walk(tree):
    if isinstance(n,ast.Call) and (ast.unparse(n.func).endswith(('addAction','addMenu')) or ast.unparse(n.func).endswith('QAction')):
        strings=[x.value for x in ast.walk(n) if isinstance(x,ast.Constant) and isinstance(x.value,str)]
        actions.append({'line':n.lineno,'call':ast.unparse(n.func),'strings':strings})
data={'source':'https://github.com/mekatrol/flatcam','commit':'d0a86cf4f1ac41a206b20f316d4a29f28a93bbff','files':files,'menuActions':sorted(actions,key=lambda x:x['line'])}
out.mkdir(exist_ok=True);(out/'broncode-inventaris.json').write_text(json.dumps(data,indent=2,ensure_ascii=False))
print(json.dumps({'modules':len(files),'plugins':sum(f['category']=='appPlugins' for f in files),'Tcl_commands':sum(f['category']=='tclCommands' for f in files),'GUI_controls':sum(len(f['controls']) for f in files),'menu_entries':len(actions),'lines':sum(f['lines'] for f in files)},indent=2))
