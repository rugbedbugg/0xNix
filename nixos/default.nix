{
  imports = [
    ./greeter.nix
  ];

  # Stock VGA 8x16: the kernel's own built-in font, pinned explicitly.
  console.font = "default8x16";
}
