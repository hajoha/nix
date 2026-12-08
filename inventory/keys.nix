# age keys that are not containers (those live in nodes.nix as `age`/`agePq`).
{
  # Post-quantum migration (see inventory/sops.nix):
  #   true   .sops.yaml lists classic (X25519) and pq recipients
  #   false  pq recipients only; every key below needs its *Pq counterpart
  classicAge = true;

  # Can decrypt every secret in the repo.
  admins = {
    fokus = "age1cag8j93g8jjw860fwecrcl4qvvmk7k9e00puehxacy6dl55ye5eqsg7h7a";
    private = "age1vm9pqxhup6gkekltk4j8k6kzxzpz5kugmtytzmc8vcphd70t73ssycmm4t";
  };
  # `age-keygen -pq` on each admin machine (ML-KEM-768 + X25519, age1pq1…)
  adminsPq = {
    # fokus = "age1pq1…";
    private = "age1pq1y8dpezm9j2zneyvvxz6lyd4flpgcxncmnuevp2kkg35wnstymgvkmmt5ekvvvgl9ay7mj74tdwqtt0asnlawvafulx7wrv34jm5eq2k58pp80naq0fcwdfdzxxc9f5cn2tdpspkyvd5zw5t9k5q3rq3s5rh2szlk3swu2wpeahcgr3v2rcrukuz6dqqrd2gf4cgu2nv3juen58y7uuv806z02cm69ylg0xqlyne7f93z8e9d73r8akjp924spw8nfvvgwz97v634z25tk7y7dxm2kqt8xxp408wq98mnglfdhs3s79mtm92qc7sfwfan8cxwfv004y0lmj9pc9t2asjfn24qq94m5xfwe2kvq0xykwu3k4rr2qstrzyey9d9dt5cfrk8vt02c4t9zey4d3cqfanzq33pch940guncsjkqucwuemyaxdmcmp2n038dd3ewqdxnl66d7uy24g2wpw528yk7m93a59294wt2kdgwn65a3apwzarshcjnvzcjphdpw0yc9dg4ar7rums6e3xppeg3t750n9tqawgrpu50cu443mvp9le93qaa75xcr6x0rq4wdqecg8khgqznj2sfhyfven24vltvqwpccaa7cngfl96ra6jhve0w6wepxvfgxdtcc7fs9yfwp6ap9awwuqhq8r995fffstg9nq94n7axlz3vyc0xl792aycysqsct6vdxhun6cw6kv2248tgwyzqka3cwkdcpdsnm3xfwkkrlywjvynuughtyy7tx6j5kwm5cqqpx5plyds3ytl08kta9kxsfvp8ncjapvjn2m2p8q62y7ytwkzenq2r33pmx2v8c227ttx5nwxzdp9qcxkxvr75hyzsuvprg4rtjnjqw80x93raxepj3c38n0pfd5kgxfdzvcjpy5ypugeqv093qmeza4d02dv7kr32nmpnrx7ptm5rsushzt8z3nmlfrsq5jfefp3evpr5f23kgkrudhke4x7xclgzs66vgzvthf3k4n6jemrgs8wcfn75ug98l2masn8wqd3gpwt55p3u23uv25zr3c88vp9nnks2ehvcywx0uy3gtrq3ed357gsfqeygs58vr4v60ry826gjg7r65tl4d5p2w4hvjutd32ew4amcqgqk3fueeq9mm0fra7f5m0vddg75gzctnuj4y06y6uanfcjxx49kxu28xskv24uf7rak75lm0qwgznmts39l3cps64j9ykzy7unzxr4x2s3m3gjnzjp20s4eq6lmkmrl5s20jwusz4v4guu6c4g39xfd64zyaqm9gfuqsv5jjrem6fhv0du20utvqwjpwd9gpdnvwve0052hw224hgphzs55jzj9dz6hygv0ttvqrqyc5myjqfap59rep799ylz42mypsk0vzfk22e5gw5gw7qgzgrtc39jd926csfku3u8jmw2rlhnwplz80x58jsuypjz2ucvx6cwjdp6ywjdjj57wh4fjvxmqqd0gq2hyjnk57fmkaau3f55grenfxqm0wc32cf5d2ghlnv55pgag0jcq42w2zjers7vxxljzp4yzajkdd2cuacvxg2m32mhzsemhdvsd9fpx3cv843z7dj4p33kf2s9wc7wrzmjy7pv0p0c4x3wjq5w53fh0dy9006gr5rvgtz49gnmyp8xezcy68tkhutq9j89yqtuu96xfd44ms5ee5z507f7jscrp2465jk880ejstw824yj2ud5crrc04cvwpeh4hn4w2tfgvzej7swpc2ghxvzn3wvnrs33xcjupl0msrn5nqrnpwjcpsvpvclxqvzdkpu8zr9t9uedhvn9xct6sa2rtuktadvswcdpw0k72h5qnpushrq2jp6u3llcu00lfc80h947vexm5zpqfjqku2ju8cy07wq0zrs6wezujgu6mpmch6xq9ue2jqe95dpew2c";
  };

  hosts = {
    homelab = "age1pcd76fcxy8d2t43f7d9eck6gg0upq59vtz4lzw0f4jvpmwmauu0qd48xwj";
    hetzner-vps-01 = "age1vdphsnzygqqr233crr2v9gdh0wvktclnz0hrddhtgmzddy0tpplssvrc2r";
    pi3-sendspin = "age150pdxatszqnp2xcgymmlgyqv3lw67epuz4vv8ptsqf5js227w5jq6g4nhs";
  };
  # generated on first activation (modules/nixos/sops-age-pq.nix); print with
  # `sops-age-pq-recipient` on the host (homelab: `homelab-age-keys`)
  hostsPq = {
    # homelab = "age1pq1…";
    # hetzner-vps-01 = "age1pq1…";
    # pi3-sendspin = "age1pq1…";
  };
}
