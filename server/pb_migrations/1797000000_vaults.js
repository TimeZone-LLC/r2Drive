migrate((app) => {
  const users = app.findCollectionByNameOrId("users");
  users.createRule = "";
  app.save(users);
  const owner = '@request.auth.id != "" && owner = @request.auth.id';
  app.save(new Collection({
    name: "vaults", type: "base",
    listRule: owner, viewRule: owner, createRule: owner,
    updateRule: null, deleteRule: null,
    fields: [
      {type:"relation", name:"owner", required:true, collectionId:users.id, maxSelect:1, cascadeDelete:true},
      {type:"number", name:"revision", required:true, onlyInt:true, min:1},
      {type:"text", name:"payload", required:true, max:1048576}
    ],
    indexes:["CREATE UNIQUE INDEX vault_revision ON vaults (owner,revision)"]
  }));
}, (app) => app.delete(app.findCollectionByNameOrId("vaults")));
