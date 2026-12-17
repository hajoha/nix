{ pkgs, ... }:

{
  # You must specify the full path to the user option
  users.users.root = {
    # home = "/root"; # This is default for root, usually not needed
    extraGroups = [ "wheel" ];

    # Define the hash directly here or via a variable
    hashedPassword = "$y$j9T$KoJZYdUoVmcHtV2WqGGDC.$w.j2Nsk3il2ynwxdYprCAU5TlN0yn70fC5qp6Rsn1H/";

    packages = with pkgs; [
      tree
      vim
      nano
      tmux
      git
    ];

    openssh.authorizedKeys.keys = [
      # post-quantum (ML-DSA-44 + Ed25519), OpenSSH >= 10.6
      "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAE/oEiJmHnHZdLcdwmiKWvdOMUefO4dn+IdHVf98aHlTNXO9d7U9ErJLuXSerSHHGG4bFezYjfra2VokdkV2Wmls3Q5oG56JycUdShbFNkmCFDs+tqcTO1nNj0gDWZDE43tkygKhsfclZ/reRopXHVketpglOS4dlNjJiOp1J+MI54jpoxeMI2inoISKKW7BeIdhHc0qJXMt+bEIAqvXa96jXeCxq2X6oEN9dzrk7gmjnIB+vbMeRYVisK5F39emlZRosH6ErVeomMeZUdm7/YFV7Io8LlZr13Mw3uW9xStHgFNH23boYho3sRDDOFbKBZcIC7IxtE8JwoeJuVADBguAY0wRyZa94TmS5thGndd04tQsFBEEymCuRC7WBGgTXP9w2MuUFaB1qy0zHgFHigMBq5S/2WD3fluQO5Ebr5tnUDJLN1Gpsqb59DUabECu022NevDMnoW7ZuonbXwmY+WrEdjOmmy6geVCr0kdbeH3nM/7WEfJKDQmi41R1n3fBWmGoyp48dwfp/SwFYhloYlngu8yiG176ZoEEAYn8rgUmGn/VIAMQLXBu5w2/lypz9KBogZpkluZj6DQDjsJzcWu/HUxHuYAipSHwWmWffZhtnDHqGTyBSVyDPSCrnffcDUsYwjf/iFuHZD2o/ia1/X8SdihPHTwbzXirGX53th2CTZJQHo5bcDaRh3gias853Sawrthdrn3+s3DLeenf4KH647fK/NjLFDrCiP3VOUJODA56ZiVIt1eO8SO65tZvbbHMXfT3SHhYl/w/G4L9a3Va5I5PrKbWoLopRtRYRuFWX5sZLihOxb3Ihoy8KsxLGFPyNozxQbIwAfLlc4AxSjLLac9bwWiJEok/GwHz2a786t5yWt1L61R81wzusuaPsi7SaYtoO7oIPvuhT+Sk23WNUwTP/M2ke5/9/h05eeetNPF+zoMxT5twNhPXw4ysW8UeogrYtzBwFh7HPu6oVeLR7vAoX9b3JPX7uLDKs+g3DNnAgqGwJ2ckZwzdVN6INeHka5jwrjavYK0NrTRchJebspCmgSc1jyg5JeUGx40gRj71GFVmAnweEuyp3QCWwqu5eN57raOo4IRBv3vJh09WWgXytYZbcOfY3re81fvxww8ebkLGbqM0ZQoo0yBJz6KNGJ9iqvreycFiNsHxwzYuYwEkJVL4kyqT+IM3Pm7pfY0id1IKhljlCNh2S4T3j0EAYOwCqxfz9FywpAwqyaYm12cG0O8S9bqqpJvvC3RYCNGh8k77ESrp2csQKkB8DxgtKyxWK8bMwiOI12xXptimwNC7Je9hqrvKkjNxLbDwSvMM1K8FMpmyokDjnxpj4tUDykiy03XhQoOo0sFKRDbgpRDRbtZ1nq7YqSw6YjeE0Hyf4/itlalwTdBtWCW0kwLRw4BTMoEPWGTtC0xkrllgDBT/3sy1FU0tXX3ZQa7sqsICDjKlbbDG4AH+/EJgHflfdZKLautfa2LdiMehBX2HwSaOtdTnFHmiRw2zc0RN4ZTcFwYs+xb6wjTteCHv4fxr/tFnzGvquye5x2zsI+3F2D58I0Z1VpWCVpajr4Fgc0v/OE8W1fTdRt5zAT6e3dW3fqK7pDRLXNAYM2w0tUKdGz6Dhkf7rF9nn9PugeJIZ+N4LhB9dkd2SmDStP4xzlK+ngMBHOsNJEpkoPW5C0O94wAblMANpiwJWHS9HzcalEu8vH1380xnhK8DIwQ9/u4c5zJMmlyRD2luWH6klgXYog3AEioYHmXbnxDkHEGD1tPY7t18x0GhuolLKDdS hajoha@bar0.foo"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIocRHpz5SimboTEV6r/YGafvLqNO5qH//VdzcInV/CB hajoha"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIINQi5Dlk3UEpkbi0lJOe0EsEnbxW5Mdhe2kf/yX/uy+ hajoha"
    ];
  };
}
