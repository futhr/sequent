[
  inputs: [
    "{mix,.check,.credo,.doctor,.formatter}.exs",
    "{bench,bin,config,lib,test}/**/*.{ex,exs}"
  ],
  locals_without_parens: [law: 2, law: 3, defghost: 2],
  export: [locals_without_parens: [law: 2, law: 3, defghost: 2]]
]
